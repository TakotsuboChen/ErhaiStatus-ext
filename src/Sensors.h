// SPDX-License-Identifier: BSD-2-Clause-Patent
// Temperatures that a Mac measures itself: the CPU, the GPU, and each NVMe drive's own sensor.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

enum { kErhaiMaxDrives = 4 };

typedef struct {
    char name[64];   // the model, as the drive reports it
    double celsius;
} ErhaiDriveTemp;

// The internal drives first.
typedef struct {
    unsigned count;
    ErhaiDriveTemp drives[kErhaiMaxDrives];
} ErhaiDriveTemps;

// The sensors in the chip of an Apple silicon Mac, looked up at the first use. A temperature is the mean of its
// sensors, in °C: which core each one is near is not documented.
@interface ErhaiChipSensors : NSObject
// The SMC's CPU sensors, else those of the whole die.
- (BOOL)hasCpu;
- (BOOL)readCpu:(double *)celsius;
- (BOOL)readGpu:(double *)celsius;
@end

// Reads the SMART data of every NVMe drive, those in Thunderbolt and USB4 enclosures included. Drives behind a USB
// bridge have no SMART interface in macOS and are left out.
ErhaiDriveTemps ErhaiReadDriveTemps(void);

NS_ASSUME_NONNULL_END
