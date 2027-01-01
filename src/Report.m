// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "Report.h"
#import "Redact.h"
#include <SystemConfiguration/SystemConfiguration.h>
#include <errno.h>
#include <sys/sysctl.h>

// The newest messages, as much as an editor opens at once.
enum { kMaxMessageBytes = 2000000, kLogSeconds = 120 };
static const NSTimeInterval kCrashSpan = 24.0 * 3600.0;

// A string or a number of a JSON object, else "-".
static NSString *field(id object, NSString *key) {
    id value = [object isKindOfClass:[NSDictionary class]] ? object[key] : nil;
    if ([value isKindOfClass:[NSNumber class]]) value = [value stringValue];
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : @"-";
}

static NSArray *list(id object, NSString *key) {
    id value = [object isKindOfClass:[NSDictionary class]] ? object[key] : nil;
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static BOOL named(NSString *name, NSArray<NSString *> *beginnings) {
    for (NSString *beginning in beginnings) if ([name hasPrefix:beginning]) return YES;
    return NO;
}

static NSString *sysctlText(NSString *name) {
    char text[4096] = "";
    size_t size = sizeof(text) - 1;
    return sysctlbyname(name.UTF8String, text, &size, NULL, 0) == 0 ? @(text) ?: @"-" : @(strerror(errno));
}

@implementation ErhaiReport {
    ErhaiReportSpec *_spec;
    NSArray<NSString *> *_names;
    NSMutableArray<NSString *> *_crashes;
    NSMutableArray<NSString *> *_messages;
    NSUInteger _messageBytes;
    BOOL _olderLeftOut;
    NSString *_logError;
}

+ (NSArray<NSString *> *)namesOfThisMac {
    NSMutableSet *names = [NSMutableSet setWithObjects:NSUserName(), NSFullUserName(), nil];
    NSString *computer = CFBridgingRelease(SCDynamicStoreCopyComputerName(NULL, NULL));
    NSString *host = CFBridgingRelease(SCDynamicStoreCopyLocalHostName(NULL));
    io_service_t platform = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"));
    NSString *serial = ErhaiRegString(ErhaiRegProperty(platform, @kIOPlatformSerialNumberKey));
    if (platform) IOObjectRelease(platform);
    for (NSString *name in @[computer ?: @"", host ?: @"", serial ?: @""]) {
        [names addObject:name];
        // macOS names a computer with the curly apostrophe, and a program may log it with the other.
        [names addObject:[name stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"]];
    }
    return names.allObjects;
}

- (instancetype)initWithSpec:(ErhaiReportSpec *)spec names:(NSArray<NSString *> *)names {
    self = [super init];
    if (!self) return nil;
    _spec = spec;
    // A name of one letter would strike out that letter everywhere.
    _names = [names filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 1"]];
    _crashes = [NSMutableArray array];
    _messages = [NSMutableArray array];
    return self;
}

- (NSString *)redacted:(NSString *)text {
    const char *names[_names.count + 1];
    for (NSUInteger i = 0; i < _names.count; ++i) names[i] = _names[i].UTF8String;
    NSMutableData *bytes = [[text dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [bytes appendBytes:"" length:1];
    erhai_redact(bytes.mutableBytes, names, _names.count);
    return @((const char *)bytes.bytes) ?: @"";
}

- (void)addLogEntry:(NSData *)json {
    id entry = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    NSString *sender = field(entry, @"senderImagePath").lastPathComponent;
    if (![field(entry, @"processImagePath").lastPathComponent isEqualToString:@"kernel"] || !named(sender, _spec.drivers)) return;
    NSArray *lines = [field(entry, @"eventMessage") componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSString *message = [NSString stringWithFormat:@"%@ (%@) %@", field(entry, @"timestamp"), sender,
                         [lines componentsJoinedByString:@" "]];
    [_messages addObject:message];
    _messageBytes += [message lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    while (_messageBytes > kMaxMessageBytes) {
        _messageBytes -= [_messages[0] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        [_messages removeObjectAtIndex:0];
        _olderLeftOut = YES;
    }
}

// A JSON object on the first line, then another. 309 is a crash of a program; the kernel's panics are among the readings.
- (void)addCrashReport:(NSData *)ips {
    NSRange end = [ips rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, ips.length)];
    if (end.location == NSNotFound) return;
    id header = [NSJSONSerialization JSONObjectWithData:[ips subdataWithRange:NSMakeRange(0, end.location)] options:0 error:nil];
    if (![field(header, @"bug_type") isEqualToString:@"309"]) return;
    id body = [NSJSONSerialization JSONObjectWithData:[ips subdataWithRange:NSMakeRange(NSMaxRange(end), ips.length - NSMaxRange(end))]
                                              options:0 error:nil];
    // An uncaught exception was thrown elsewhere than in the abort it ends in.
    NSArray *frames = list(body, @"lastExceptionBacktrace"), *threads = list(body, @"threads"), *images = list(body, @"usedImages");
    NSUInteger thread = (NSUInteger)field(body, @"faultingThread").integerValue;
    if (frames.count == 0 && thread < threads.count) frames = list(threads[thread], @"frames");

    NSString *process = field(body, @"procName");
    BOOL ours = named(process, _spec.programs);
    NSMutableArray<NSString *> *stack = [NSMutableArray array];
    for (id frame in frames) {
        NSUInteger index = (NSUInteger)field(frame, @"imageIndex").integerValue;
        NSString *image = field(index < images.count ? images[index] : nil, @"name");
        ours |= named(image, _spec.programs);
        [stack addObject:[NSString stringWithFormat:@"%@+%@", image, field(frame, @"imageOffset")]];
    }
    if (!ours) return;
    id exception = [body objectForKey:@"exception"], termination = [body objectForKey:@"termination"];
    [_crashes addObject:[NSString stringWithFormat:@"%@ %@: %@ %@ %@, ended by %@ %@\n  %@", field(header, @"timestamp"), process,
                         field(exception, @"type"), field(exception, @"signal"), field(exception, @"codes"),
                         field(termination, @"namespace"), field(termination, @"code"), [stack componentsJoinedByString:@"\n  "]]];
}

- (NSArray<NSString *> *)readings {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *name in _spec.sysctls) [lines addObject:[NSString stringWithFormat:@"%@: %@", name, sysctlText(name)]];
    for (NSString *className in [_spec.properties.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(className.UTF8String));
        for (NSString *key in _spec.properties[className]) {
            [lines addObject:[NSString stringWithFormat:@"%@ %@: %@", className, key, ErhaiRegProperty(service, key) ?: @"-"]];
        }
        if (service) IOObjectRelease(service);
    }
    return lines;
}

- (NSString *)textWithHead:(NSString *)head {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    void (^section)(NSString *, NSArray<NSString *> *) = ^(NSString *title, NSArray<NSString *> *content) {
        [lines addObject:[NSString stringWithFormat:@"\n== %@ ==", title]];
        [lines addObjectsFromArray:content.count ? content : @[@"none"]];
    };
    section(@"Device", [self readings]);
    section(@"Crashes of the last day", _crashes);
    section(_olderLeftOut ? @"Driver messages, the newest of the last hour" : @"Driver messages of the last hour", _messages);
    if (_logError) section(@"The log was not read to its end", @[_logError]);
    return [NSString stringWithFormat:@"%@\n%@\n", head, [self redacted:[lines componentsJoinedByString:@"\n"]]];
}

- (void)readCrashReports {
    NSDate *since = [NSDate dateWithTimeIntervalSinceNow:-kCrashSpan];
    NSMutableDictionary<NSURL *, NSDate *> *recent = [NSMutableDictionary dictionary];
    for (NSString *base in @[@"/", NSHomeDirectory()]) {
        NSURL *directory = [NSURL fileURLWithPath:[base stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"]];
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
                                                        includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:nil]) {
            NSDate *modified = nil;
            [file getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
            if ([file.pathExtension isEqualToString:@"ips"] && [modified compare:since] == NSOrderedDescending) recent[file] = modified;
        }
    }
    for (NSURL *file in [recent keysSortedByValueUsingSelector:@selector(compare:)]) {
        @autoreleasepool {
            NSData *ips = [NSData dataWithContentsOfURL:file];
            if (ips) [self addCrashReport:ips];
        }
    }
}

- (void)readLog {
    if (_spec.drivers.count == 0) return;
    NSMutableArray<NSString *> *senders = [NSMutableArray array];
    for (NSString *beginning in _spec.drivers) [senders addObject:[NSString stringWithFormat:@"sender BEGINSWITH \"%@\"", beginning]];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/log"];
    task.arguments = @[@"show", @"--last", @"1h", @"--style", @"ndjson", @"--predicate",
                       [NSString stringWithFormat:@"process == \"kernel\" AND (%@)", [senders componentsJoinedByString:@" OR "]]];
    NSPipe *output = [NSPipe pipe], *errors = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = errors;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        _logError = error.localizedDescription;
        return;
    }
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_group_t reading = dispatch_group_create();
    __block NSData *said = nil;
    dispatch_group_async(reading, queue, ^{ said = [errors.fileHandleForReading readDataToEndOfFile]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)kLogSeconds * (int64_t)NSEC_PER_SEC), queue, ^{
        if (task.running) [task terminate];
    });

    NSData *newline = [NSData dataWithBytes:"\n" length:1];
    NSMutableData *pending = [NSMutableData data];
    for (BOOL more = YES; more;) {
        @autoreleasepool {
            NSData *chunk = output.fileHandleForReading.availableData;
            more = chunk.length > 0;
            [pending appendData:chunk];
            NSUInteger start = 0;
            NSRange end;
            while ((end = [pending rangeOfData:newline options:0 range:NSMakeRange(start, pending.length - start)]).location != NSNotFound) {
                @autoreleasepool {
                    [self addLogEntry:[pending subdataWithRange:NSMakeRange(start, end.location - start)]];
                }
                start = NSMaxRange(end);
            }
            [pending replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
        }
    }
    [task waitUntilExit];
    dispatch_group_wait(reading, DISPATCH_TIME_FOREVER);
    if (task.terminationStatus != 0) {
        _logError = [NSString stringWithFormat:@"log show: status %d %@", task.terminationStatus,
                     [[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding] ?: @""];
    }
}

- (NSURL *)collectInto:(NSURL *)directory head:(NSString *)head error:(NSError **)error {
    [self readCrashReports];
    [self readLog];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [NSString stringWithFormat:@"ErhaiStatus-%@.txt", [formatter stringFromDate:[NSDate date]]];
    NSURL *file = [directory URLByAppendingPathComponent:name];
    NSData *text = [[self textWithHead:head] dataUsingEncoding:NSUTF8StringEncoding];
    return [text writeToURL:file options:NSDataWritingWithoutOverwriting error:error] ? file : nil;
}

@end
