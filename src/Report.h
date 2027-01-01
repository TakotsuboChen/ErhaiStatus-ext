// SPDX-License-Identifier: BSD-2-Clause-Patent
// The file that goes with a bug report. It takes only what the profile names: what the platform's own drivers logged, crashes of its own
// programs, and readings of the device. Names and addresses are then struck out, and nothing is sent: the user reads the file first.
#import <Foundation/Foundation.h>
#import "Profile.h"

NS_ASSUME_NONNULL_BEGIN

@interface ErhaiReport : NSObject

// The user's, the computer's and the serial number.
+ (NSArray<NSString *> *)namesOfThisMac;

- (instancetype)initWithSpec:(ErhaiReportSpec *)spec names:(NSArray<NSString *> *)names;

// One line of `log show --style ndjson`.
- (void)addLogEntry:(NSData *)json;
// An .ips file.
- (void)addCrashReport:(NSData *)ips;
- (NSString *)textWithHead:(NSString *)head;

// Reads the last hour of the log and the last day's crash reports, which may take minutes, and writes the report.
- (nullable NSURL *)collectInto:(NSURL *)directory head:(NSString *)head error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
