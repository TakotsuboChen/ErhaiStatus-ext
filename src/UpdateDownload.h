// SPDX-License-Identifier: BSD-2-Clause-Patent
// Downloading the platform's update with the command of the profile, as root after one administrator prompt.
#import <Foundation/Foundation.h>
#import "Profile.h"

NS_ASSUME_NONNULL_BEGIN

// On the main queue: progress, 0 to 1, while the command runs, then completion: done, or what went wrong, which is nil when the
// user dismissed the prompt.
void ErhaiDownloadUpdate(ErhaiUpdateSpec *spec, NSString *version, BOOL mirrors, NSString *prompt,
                         void (^progress)(double fraction), void (^completion)(BOOL done, NSString *_Nullable error));

NS_ASSUME_NONNULL_END
