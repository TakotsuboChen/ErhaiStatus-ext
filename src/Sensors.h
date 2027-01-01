// SPDX-License-Identifier: BSD-2-Clause-Patent
// What a Mac's own sensors report: the temperatures of the CPU and the GPU, the fans, and each NVMe drive's SMART data.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

enum { kErhaiMaxDrives = 4, kErhaiMaxFans = 4 };

typedef struct {
    char name[64];   // the model, as the drive reports it
    BOOL temperatureValid;
    double celsius;
    BOOL healthValid;
    // 100 less the share of its rated life that the drive says is used.
    double healthPct;
    // Of its mounted volumes that the Finder shows; a total of 0 when there are none.
    uint64_t usedBytes;
    uint64_t totalBytes;
    BOOL startup;        // holds the system that runs
    uint64_t entryID;    // of the drive in the IORegistry
} ErhaiDrive;

// The internal drives first.
typedef struct {
    unsigned count;
    ErhaiDrive items[kErhaiMaxDrives];
} ErhaiDrives;

// The chip's sensors and the fans of an Apple silicon Mac, looked up at the first use. A temperature is the mean of its
// sensors, in °C: which core each one is near is not documented.
@interface ErhaiChipSensors : NSObject
// The SMC's CPU sensors, else those of the whole die.
- (BOOL)readCpu:(double *)celsius;
- (BOOL)readGpu:(double *)celsius;
// The fans' speeds in RPM, 0 for one that stands still; returns how many there are.
- (unsigned)readFans:(double *)rpm;
@end

// Reads the SMART data and the space of every NVMe drive, those in Thunderbolt and USB4 enclosures included, and returns once each has
// answered. Drives behind a USB bridge have no SMART interface in macOS and are left out.
ErhaiDrives ErhaiReadDrives(void);

NS_ASSUME_NONNULL_END
