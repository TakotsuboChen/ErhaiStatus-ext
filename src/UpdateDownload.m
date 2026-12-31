// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "UpdateDownload.h"

static NSString *const kRunAsRoot =
    @"on run argv\n"
     "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges\n"
     "end run";

static NSString *quoted(NSString *word) {
    return [NSString stringWithFormat:@"'%@'", [word stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

// The command says in the file "bytes" how much there is to download, and what it downloads grows beside it.
static double fractionOf(NSString *package) {
    NSURL *directory = [NSURL fileURLWithPath:package isDirectory:YES];
    double total = [NSString stringWithContentsOfURL:[directory URLByAppendingPathComponent:@"bytes"]
                                            encoding:NSUTF8StringEncoding error:nil].doubleValue;
    double have = 0.0;
    for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
                                                    includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 error:nil]) {
        NSNumber *size = nil;
        if ([file getResourceValue:&size forKey:NSURLFileSizeKey error:nil]) have += size.doubleValue;
    }
    return total > 0.0 ? MIN(have / total, 1.0) : 0.0;
}

// osascript: "0:83: execution error: MESSAGE (STATUS)".
static NSString *messageOf(NSString *output) {
    NSRange start = [output rangeOfString:@"execution error: "];
    NSString *message = start.location == NSNotFound ? output : [output substringFromIndex:NSMaxRange(start)];
    return [message stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

void ErhaiDownloadUpdate(ErhaiUpdateSpec *spec, NSString *version, BOOL mirrors, NSString *prompt,
                         void (^progress)(double), void (^completion)(BOOL, NSString *)) {
    NSMutableArray *words = [NSMutableArray arrayWithObjects:quoted(spec.command), quoted(version), nil];
    if (mirrors) [words addObject:quoted(spec.mirrorsArgument)];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", kRunAsRoot, [words componentsJoinedByString:@" "], prompt];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    NSPipe *errors = [NSPipe pipe];
    task.standardError = errors;

    progress(0.0);
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        (void)t;
        if (task.running) progress(fractionOf(spec.package));
    }];
    task.terminationHandler = ^(NSTask *ended) {
        NSData *data = [errors.fileHandleForReading readDataToEndOfFile];
        NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            [timer invalidate];
            BOOL done = ended.terminationStatus == 0;
            completion(done, done || [output containsString:@"(-128)"] ? nil : messageOf(output));
        });
    };
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        [timer invalidate];
        completion(NO, error.localizedDescription);
    }
}
