// SPDX-License-Identifier: BSD-2-Clause-Patent
// What a problem report takes of the log and of crash reports, and what it strikes out. With -CollectTo it also collects one of this Mac.
#import "Report.h"
#import <assert.h>

static BOOL has(NSString *text, NSString *part) { return [text containsString:part]; }

static NSData *json(id object) { return [NSJSONSerialization dataWithJSONObject:object options:0 error:nil]; }

static NSData *entry(NSString *process, NSString *sender, NSString *message) {
    return json(@{ @"timestamp": @"2027-01-01 10:00:00.000000+0800", @"processImagePath": process, @"senderImagePath": sender,
                   @"eventMessage": message, @"subsystem": @"", @"processID": @0 });
}

// The second image is the one that faulted, and 0x10 in it.
static NSData *crashReport(NSString *type, NSString *process, NSString *faulted) {
    NSMutableData *ips = [json(@{ @"bug_type": type, @"timestamp": @"2027-01-01 10:00:00.00 +0800", @"app_name": process }) mutableCopy];
    [ips appendBytes:"\n" length:1];
    [ips appendData:json(@{
        @"procName": process, @"procPath": @"/Users/someone/secret", @"faultingThread": @1, @"crashReporterKey": @"SECRET-KEY",
        @"exception": @{ @"type": @"EXC_BAD_ACCESS", @"signal": @"SIGSEGV", @"codes": @"0x1, 0x8" },
        @"termination": @{ @"namespace": @"SIGNAL", @"code": @11 }, @"asi": @{ @"libsystem_c.dylib": @[@"secret text"] },
        @"threads": @[@{ @"frames": @[] }, @{ @"frames": @[@{ @"imageOffset": @16, @"imageIndex": @1 },
                                                         @{ @"imageOffset": @32, @"imageIndex": @2 },
                                                         @{ @"imageOffset": @48, @"imageIndex": @9 }] }],
        @"usedImages": @[@{ @"name": @"first" }, @{ @"name": faulted, @"path": @"/Users/someone/secret" }, @{ @"base": @0 }],
    })];
    return ips;
}

int main(void) {
    @autoreleasepool {
        ErhaiReportSpec *spec = [ErhaiProfile load].report;   // -ProfilePath, the example
        assert([spec.drivers containsObject:@"Sm8750"] && [spec.programs containsObject:@"WindowServer"]);
        assert([spec.sysctls containsObject:@"machdep.sm8750_last_reset"] && [spec.properties[@"ErhaiPower"] containsObject:@"LastCharge"]);

        ErhaiReport *report = [[ErhaiReport alloc] initWithSpec:spec names:@[@"", @"x", @"someone", @"Some One’s Tablet"]];
        NSString *kext = @"/System/Library/Extensions/Sm8750Wifi.kext/Contents/MacOS/Sm8750Wifi";
        [report addLogEntry:entry(@"/kernel", kext, @"linked with 02:00:5e:10:20:30\nfor Someone on Some One’s Tablet")];
        [report addLogEntry:entry(@"/kernel", @"/kernel", @"of the kernel")];
        [report addLogEntry:entry(@"/kernel", @"/System/Library/Extensions/IOHIDFamily.kext/IOHIDFamily", @"of another driver")];
        [report addLogEntry:entry(@"/Applications/Sm8750.app/Sm8750", kext, @"of a program")];
        for (NSData *bad in @[[NSData data], [@"not JSON" dataUsingEncoding:NSUTF8StringEncoding], json(@[@1]), json(@{}),
                              json(@{ @"processImagePath": @1, @"senderImagePath": @[] })]) {
            [report addLogEntry:bad];
            [report addCrashReport:bad];
        }

        [report addCrashReport:crashReport(@"309", @"WindowServer", @"QuartzCore")];
        [report addCrashReport:crashReport(@"309", @"Game", @"TurnipMetal")];
        [report addCrashReport:crashReport(@"309", @"Browser", @"libobjc.A.dylib")];
        [report addCrashReport:crashReport(@"210", @"erhai-panel", @"erhai-panel")];
        [report addCrashReport:[@"{\"bug_type\":\"309\"}\n{\"threads\":1,\"usedImages\":{}}" dataUsingEncoding:NSUTF8StringEncoding]];

        NSString *text = [report textWithHead:@"someone/project"];
        assert([text hasPrefix:@"someone/project\n"]);   // The head is the app's own, with the address of the platform's issues.
        assert(has(text, @"(Sm8750Wifi) linked with ***************** for ******* on "));
        for (NSString *other in @[@"of the kernel", @"of another driver", @"of a program", @"Browser", @"erhai-panel", @"Tablet", @"Someone",
                                  @"ecret", @"SECRET"]) assert(!has(text, other));
        assert(has(text, @"WindowServer: EXC_BAD_ACCESS SIGSEGV 0x1, 0x8, ended by SIGNAL 11\n  QuartzCore+16\n  -+32\n  -+48\n"));
        assert(has(text, @"Game: EXC_BAD_ACCESS") && has(text, @"  TurnipMetal+16\n"));
        assert(has(text, @"ErhaiPower LastCharge: ") && has(text, @"machdep.sm8750_last_reset: "));

        // The newest messages stay.
        NSString *filler = [@"" stringByPaddingToLength:1000 withString:@"filler " startingAtIndex:0];
        for (int i = 0; i < 2500; ++i) [report addLogEntry:entry(@"/kernel", kext, [NSString stringWithFormat:@"%@ no. %d.", filler, i])];
        text = [report textWithHead:@""];
        assert(text.length < 2100000 && has(text, @"no. 2499.") && !has(text, @"no. 0.") && !has(text, @"linked with"));
        assert(has(text, @"the newest of the last hour"));

        NSString *directory = [NSUserDefaults.standardUserDefaults stringForKey:@"CollectTo"];
        if (directory) {
            NSError *error = nil;
            NSURL *file = [[[ErhaiReport alloc] initWithSpec:spec names:[ErhaiReport namesOfThisMac]]
                collectInto:[NSURL fileURLWithPath:directory] head:@"report_test" error:&error];
            if (!file) NSLog(@"%@", error);
            assert(file);
            printf("%s\n", file.path.UTF8String);
        }
    }
    return 0;
}
