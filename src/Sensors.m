// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "Sensors.h"
#import "Registry.h"
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>
#include <IOKit/storage/IOStorageProtocolCharacteristics.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <unistd.h>

// IOKit exports these but no public header declares them.
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct CF_BRIDGED_TYPE(id) __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEvent *IOHIDEventRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options,
                                                 int64_t timestamp);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

enum {
    kHIDPageAppleVendor = 0xff00,
    kHIDUsageTemperatureSensor = 0x0005,
    kHIDEventTypeTemperature = 15,
    kHIDEventFieldTemperatureLevel = kHIDEventTypeTemperature << 16,
};

static BOOL plausible(double celsius) {
    return celsius > 0.0 && celsius < 130.0;
}

// The mean of the plausible values: a sensor of a block that is powered off reads 0 or less.
typedef struct {
    double sum;
    unsigned count;
} ErhaiMean;

static void addTo(ErhaiMean *mean, double celsius) {
    if (!plausible(celsius)) return;
    mean->sum += celsius;
    ++mean->count;
}

static BOOL readMean(ErhaiMean mean, double *celsius) {
    if (mean.count == 0) return NO;
    *celsius = mean.sum / mean.count;
    return YES;
}

#pragma mark - SMC

// The request and the reply of the AppleSMC user client's one method.
typedef struct {
    uint32_t key;
    uint8_t version[8];
    uint8_t powerLimits[16];
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
    uint8_t padding[3];
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint32_t index;
    uint8_t bytes[32];
} ErhaiSMCMessage;
_Static_assert(sizeof(ErhaiSMCMessage) == 80, "the size AppleSMC takes");

enum {
    kSMCSelector = 2,
    kSMCReadKey = 5,
    kSMCKeyAtIndex = 8,
    kSMCKeyInfo = 9,
    kMaxSMCKeys = 64,
};

typedef struct {
    unsigned count;
    uint32_t keys[kMaxSMCKeys];
} ErhaiSMCKeys;

static BOOL callSMC(io_connect_t smc, uint8_t command, ErhaiSMCMessage *message) {
    ErhaiSMCMessage reply = {0};
    size_t size = sizeof(reply);
    message->command = command;
    if (IOConnectCallStructMethod(smc, kSMCSelector, message, sizeof(*message), &reply, &size) != KERN_SUCCESS ||
        reply.result != 0) return NO;
    *message = reply;
    return YES;
}

static BOOL readSMCKey(io_connect_t smc, uint32_t key, uint32_t type, uint32_t size, void *value) {
    ErhaiSMCMessage info = { .key = key };
    if (!callSMC(smc, kSMCKeyInfo, &info) || info.dataType != type || info.dataSize != size) return NO;
    ErhaiSMCMessage data = { .key = key, .dataSize = size };
    if (!callSMC(smc, kSMCReadKey, &data)) return NO;
    memcpy(value, data.bytes, size);
    return YES;
}

static BOOL readSMCMean(io_connect_t smc, const ErhaiSMCKeys *keys, double *celsius) {
    ErhaiMean mean = {0};
    for (unsigned i = 0; i < keys->count; ++i) {
        float value = 0;
        if (readSMCKey(smc, keys->keys[i], 'flt ', sizeof(value), &value)) addTo(&mean, value);
    }
    return readMean(mean, celsius);
}

static BOOL keyAt(io_connect_t smc, uint32_t index, uint32_t *key) {
    ErhaiSMCMessage at = { .index = index };
    if (!callSMC(smc, kSMCKeyAtIndex, &at)) return NO;
    *key = at.key;
    return YES;
}

// The keys with the prefix of first. The SMC numbers its keys, which may be thousands, in their order: the first is found by halves.
static ErhaiSMCKeys keysFrom(io_connect_t smc, uint32_t total, uint32_t first) {
    ErhaiSMCKeys found = {0};
    uint32_t low = 0, high = total, key = 0;
    while (low < high) {
        uint32_t middle = low + (high - low) / 2;
        if (!keyAt(smc, middle, &key)) return found;
        if (key < first) low = middle + 1;
        else high = middle;
    }
    while (low < total && found.count < kMaxSMCKeys && keyAt(smc, low++, &key) && key >> 16 == first >> 16) {
        found.keys[found.count++] = key;
    }
    return found;
}

@implementation ErhaiChipSensors {
    BOOL _lookedUp;
    io_connect_t _smc;
    ErhaiSMCKeys _cpuKeys;
    ErhaiSMCKeys _gpuKeys;
    unsigned _fanCount;
    id _hidClient;   // the services are usable only while their client lives
    NSArray *_dieServices;
}

- (void)dealloc {
    if (_smc) IOServiceClose(_smc);
}

- (void)lookUp {
    if (_lookedUp) return;
    _lookedUp = YES;
#if !defined(__arm64__)
    return;   // Tp and Tg mean other parts in an Intel Mac's SMC
#endif
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &_smc);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) {
        _smc = 0;
        return;
    }
    uint8_t fans = 0;
    if (readSMCKey(_smc, 'FNum', 'ui8 ', sizeof(fans), &fans)) _fanCount = MIN(fans, (unsigned)kErhaiMaxFans);
    uint32_t total = 0;
    if (!readSMCKey(_smc, '#KEY', 'ui32', sizeof(total), &total)) return;
    total = CFSwapInt32BigToHost(total);
    _cpuKeys = keysFrom(_smc, total, 'Tp\0\0');
    _gpuKeys = keysFrom(_smc, total, 'Tg\0\0');
}

- (void)findDieServices {
    _dieServices = @[];
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return;
    IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)@{
        @"PrimaryUsagePage": @(kHIDPageAppleVendor), @"PrimaryUsage": @(kHIDUsageTemperatureSensor) });
    _hidClient = CFBridgingRelease(client);
    NSArray *all = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
    NSMutableArray *die = [NSMutableArray array];
    for (id service in all) {
        id name = CFBridgingRelease(IOHIDServiceClientCopyProperty((__bridge IOHIDServiceClientRef)service,
                                                                   CFSTR("Product")));
        if ([name isKindOfClass:[NSString class]] && [name hasPrefix:@"PMU tdie"]) [die addObject:service];
    }
    _dieServices = [die copy];
}

- (BOOL)readCpu:(double *)celsius {
    [self lookUp];
    if (readSMCMean(_smc, &_cpuKeys, celsius)) return YES;
    if (!_dieServices) [self findDieServices];
    ErhaiMean mean = {0};
    for (id service in _dieServices) {
        IOHIDEventRef event = IOHIDServiceClientCopyEvent((__bridge IOHIDServiceClientRef)service,
                                                          kHIDEventTypeTemperature, 0, 0);
        if (!event) continue;
        addTo(&mean, IOHIDEventGetFloatValue(event, kHIDEventFieldTemperatureLevel));
        CFRelease(event);
    }
    return readMean(mean, celsius);
}

- (BOOL)readGpu:(double *)celsius {
    [self lookUp];
    return readSMCMean(_smc, &_gpuKeys, celsius);
}

- (unsigned)readFans:(double *)rpm {
    [self lookUp];
    unsigned n = 0;
    for (unsigned i = 0; i < _fanCount; ++i) {
        float value = 0;
        if (readSMCKey(_smc, 'F0Ac' + (i << 16), 'flt ', sizeof(value), &value) && value >= 0) rpm[n++] = value;
    }
    return n;
}

@end

#pragma mark - Drives

// A drive serves one SMART client at a time and refuses the others, so another app that reads it is waited for: a
// reading takes a millisecond or two.
static void readSMART(io_service_t service, ErhaiDrive *drive) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    for (unsigned attempt = 0; attempt < 5; ++attempt) {
        if (attempt > 0) usleep(2000);
        if (IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID, kIOCFPlugInInterfaceID, &plugin,
                                              &score) == KERN_SUCCESS && plugin) break;
        plugin = NULL;
    }
    if (!plugin) return;
    IONVMeSMARTInterface **smart = NULL;
    if ((*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart) == S_OK && smart) {
        NVMeSMARTData data = {0};
        if ((*smart)->SMARTReadData(smart, &data) == kIOReturnSuccess) {
            drive->celsius = (double)data.TEMPERATURE - 273.0;   // whole kelvins; 0 when the drive does not say
            drive->healthPct = MAX(0.0, 100.0 - data.PERCENTAGE_USED);   // the used share may pass 100
            drive->temperatureValid = plausible(drive->celsius);
            drive->healthValid = YES;
        }
        (*smart)->Release(smart);
    }
    IODestroyPlugInInterface(plugin);
}

static NSString *memberOf(io_service_t drive, NSString *key, NSString *member) {
    NSDictionary *dict = ErhaiRegProperty(drive, key);
    return [dict isKindOfClass:[NSDictionary class]] ? ErhaiRegString(dict[member]) : nil;
}

// The drive below a volume's disk, through the partition and the APFS container; 0 when there is none.
static uint64_t driveOfDisk(const char *bsdName) {
    io_registry_entry_t entry = IOServiceGetMatchingService(kIOMainPortDefault,
                                                            IOBSDNameMatching(kIOMainPortDefault, 0, bsdName));
    while (entry && !IOObjectConformsTo(entry, "IOBlockStorageDevice")) {
        io_registry_entry_t parent = 0;
        kern_return_t kr = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent);
        IOObjectRelease(entry);
        entry = kr == KERN_SUCCESS ? parent : 0;
    }
    uint64_t identifier = 0;
    if (entry) {
        IORegistryEntryGetRegistryEntryID(entry, &identifier);
        IOObjectRelease(entry);
    }
    return identifier;
}

static void readSpace(ErhaiDrives *drives) {
    int count = getfsstat(NULL, 0, MNT_NOWAIT);
    if (count <= 0) return;
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)count * sizeof(struct statfs)];
    struct statfs *mounts = buffer.mutableBytes;
    count = getfsstat(mounts, (int)buffer.length, MNT_NOWAIT);
    NSMutableSet<NSString *> *counted = [NSMutableSet set];
    for (int i = 0; i < count; ++i) {
        const char *device = mounts[i].f_mntfromname;
        if ((mounts[i].f_flags & MNT_DONTBROWSE) || strncmp(device, "/dev/disk", 9) != 0) continue;
        const char *disk = device + 5;
        // The volumes of an APFS container share its space, and each reports all of it.
        NSString *pool = @(disk);
        if (strcmp(mounts[i].f_fstypename, "apfs") == 0) {
            pool = [NSString stringWithFormat:@"disk%d", atoi(disk + 4)];
        }
        uint64_t identifier = driveOfDisk(disk);
        for (unsigned d = 0; identifier && d < drives->count; ++d) {
            ErhaiDrive *drive = &drives->items[d];
            if (drive->entryID != identifier) continue;
            if (strcmp(mounts[i].f_mntonname, "/") == 0) drive->startup = YES;
            struct statfs fs;
            if ([counted containsObject:pool] || statfs(mounts[i].f_mntonname, &fs) != 0) break;
            [counted addObject:pool];
            uint64_t total = (uint64_t)fs.f_blocks * fs.f_bsize, available = (uint64_t)fs.f_bavail * fs.f_bsize;
            drive->totalBytes += total;
            drive->usedBytes += total > available ? total - available : 0;
            break;
        }
    }
}

ErhaiDrives ErhaiReadDrives(void) {
    ErhaiDrives out = {0};
    NSDictionary *match = @{ @kIOProviderClassKey: @"IOBlockStorageDevice",
                             @kIOPropertyMatchKey: @{ @"NVMe SMART Capable": @YES } };
    io_iterator_t drives = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, (CFDictionaryRef)CFBridgingRetain(match), &drives)
        != KERN_SUCCESS) return out;
    unsigned internal = 0;
    io_service_t drive;
    while ((drive = IOIteratorNext(drives))) {
        ErhaiDrive item = {0};
        if (out.count < kErhaiMaxDrives) {
            readSMART(drive, &item);
            IORegistryEntryGetRegistryEntryID(drive, &item.entryID);
            NSString *model = memberOf(drive, @kIOPropertyDeviceCharacteristicsKey, @kIOPropertyProductNameKey);
            model = [model stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            strlcpy(item.name, model.length > 0 ? model.UTF8String : "SSD", sizeof(item.name));
            BOOL external = [memberOf(drive, @kIOPropertyProtocolCharacteristicsKey,
                                      @kIOPropertyPhysicalInterconnectLocationKey) isEqual:@kIOPropertyExternalKey];
            unsigned at = external ? out.count : internal++;
            memmove(&out.items[at + 1], &out.items[at], (out.count - at) * sizeof(item));
            out.items[at] = item;
            ++out.count;
        }
        IOObjectRelease(drive);
    }
    IOObjectRelease(drives);
    if (out.count > 0) readSpace(&out);
    return out;
}
