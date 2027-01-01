// SPDX-License-Identifier: BSD-2-Clause-Patent
#import <Foundation/Foundation.h>

// Temporarily pauses CoreBrightness auto-brightness across sleep/wake when the kernel
// boots with erhai-usb-vbus-sleep=1. Without this, corebrightnessd either blocks
// WindowServer CBPolicy on CFPrefsD while the external NVMe rebinds (~1.7 s) or waits on
// its hardcoded 1.0 s auto-brightness TIMEOUT when ALS delivery is deferred.
@interface ErhaiAutoBrightnessWakeGuard : NSObject
@property (nonatomic, readonly, getter=isActive) BOOL active;
- (void)start;
- (void)prepareForSleep;
- (void)scheduleRestoreAfterWake;
- (void)restoreImmediately;
@end
