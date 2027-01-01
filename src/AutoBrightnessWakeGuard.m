// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "AutoBrightnessWakeGuard.h"
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <os/log.h>
#import <sys/sysctl.h>

static NSString *const kRestoreKey = @"ErhaiRestoreAutoBrightness";
static NSString *const kAutoBrightnessKey = @"CBAutoBrightnessEnabled";
static NSString *const kAutoBrightnessMirrorKey = @"DisplayBrightnessAuto";
static NSString *const kCoreBrightnessPath =
    @"/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness";
static const NSTimeInterval kWakeRestoreDelay = 2.5;

typedef void *(*ErhaiCopyDisplayPropFn)(id, SEL, id, unsigned long long);
typedef void *(*ErhaiCopyGlobalPropFn)(id, SEL, id);
typedef BOOL (*ErhaiSetDisplayPropFn)(id, SEL, id, id, unsigned long long);
typedef BOOL (*ErhaiSetGlobalPropFn)(id, SEL, id, id);

static BOOL ErhaiBootArgsHaveToken(const char *bootArgs, const char *token) {
    if (!bootArgs || !token || !*token) return NO;
    size_t tokLen = strlen(token);
    const char *p = bootArgs;
    while ((p = strstr(p, token)) != NULL) {
        BOOL leftOK = (p == bootArgs) || p[-1] == ' ' || p[-1] == '\t';
        char after = p[tokLen];
        BOOL rightOK = (after == '\0' || after == ' ' || after == '\t');
        if (leftOK && rightOK) return YES;
        p += tokLen;
    }
    return NO;
}

static BOOL ErhaiHasVbusSleepBootArg(void) {
    char buf[2048] = {0};
    size_t len = sizeof(buf) - 1;
    if (sysctlbyname("kern.bootargs", buf, &len, NULL, 0) == 0) {
        buf[sizeof(buf) - 1] = '\0';
        if (ErhaiBootArgsHaveToken(buf, "erhai-usb-vbus-sleep=1")) return YES;
    }
    io_registry_entry_t chosen = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/chosen");
    if (!chosen) return NO;
    CFTypeRef val = IORegistryEntryCreateCFProperty(chosen, CFSTR("erhai-boot-args"), kCFAllocatorDefault, 0);
    IOObjectRelease(chosen);
    if (!val) return NO;
    id obj = CFBridgingRelease(val);
    if ([obj isKindOfClass:NSData.class]) {
        NSData *data = (NSData *)obj;
        NSMutableData *nul = [data mutableCopy];
        [nul appendBytes:"" length:1];
        return ErhaiBootArgsHaveToken((const char *)nul.bytes, "erhai-usb-vbus-sleep=1");
    }
    if ([obj isKindOfClass:NSString.class]) {
        return ErhaiBootArgsHaveToken(((NSString *)obj).UTF8String, "erhai-usb-vbus-sleep=1");
    }
    return NO;
}

@implementation ErhaiAutoBrightnessWakeGuard {
    os_log_t _log;
    void *_cbHandle;
    id _client;
    SEL _copyDisplaySel;
    SEL _copyGlobalSel;
    SEL _setDisplaySel;
    SEL _setGlobalSel;
    BOOL _active;
    BOOL _pendingRestore;
    unsigned long long _savedDisplayID;
    NSTimer *_restoreTimer;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _log = os_log_create("org.erhai.status", "aab-wake-guard");
    return self;
}

- (void)dealloc {
    [_restoreTimer invalidate];
    _restoreTimer = nil;
    _client = nil;
    if (_cbHandle) {
        dlclose(_cbHandle);
        _cbHandle = NULL;
    }
}

- (BOOL)isActive {
    return _active;
}

- (BOOL)ensureClient {
    if (_client) return YES;
    _cbHandle = dlopen(kCoreBrightnessPath.UTF8String, RTLD_LAZY);
    Class cls = NSClassFromString(@"BrightnessSystemClient");
    if (!cls) {
        os_log_error(_log, "BrightnessSystemClient unavailable (dlopen=%{public}d)", _cbHandle != NULL);
        return NO;
    }
    _copyDisplaySel = NSSelectorFromString(@"copyPropertyForKey:andDisplay:");
    _copyGlobalSel = NSSelectorFromString(@"copyPropertyForKey:");
    _setDisplaySel = NSSelectorFromString(@"setProperty:withKey:andDisplay:");
    _setGlobalSel = NSSelectorFromString(@"setProperty:forKey:");
    _client = [[cls alloc] init];
    if (!_client) {
        os_log_error(_log, "failed to allocate BrightnessSystemClient");
        return NO;
    }
    return YES;
}

- (unsigned long long)targetDisplayID {
    CGDirectDisplayID mainID = CGMainDisplayID();
    return mainID ? (unsigned long long)mainID : 1ULL;
}

- (NSNumber *)readAutoBrightnessForDisplay:(unsigned long long *)outDisplayID usedGlobal:(BOOL *)outGlobal {
    if (![self ensureClient]) return nil;
    unsigned long long candidates[2] = { [self targetDisplayID], 1ULL };
    if ([_client respondsToSelector:_copyDisplaySel]) {
        for (int i = 0; i < 2; i++) {
            if (i == 1 && candidates[1] == candidates[0]) break;
            id val = (__bridge_transfer id)((ErhaiCopyDisplayPropFn)objc_msgSend)(
                _client, _copyDisplaySel, kAutoBrightnessKey, candidates[i]);
            if ([val isKindOfClass:NSNumber.class]) {
                if (outDisplayID) *outDisplayID = candidates[i];
                if (outGlobal) *outGlobal = NO;
                return (NSNumber *)val;
            }
        }
    }
    if ([_client respondsToSelector:_copyGlobalSel]) {
        id val = (__bridge_transfer id)((ErhaiCopyGlobalPropFn)objc_msgSend)(
            _client, _copyGlobalSel, kAutoBrightnessKey);
        if ([val isKindOfClass:NSNumber.class]) {
            if (outDisplayID) *outDisplayID = candidates[0];
            if (outGlobal) *outGlobal = YES;
            return (NSNumber *)val;
        }
    }
    if ([_client respondsToSelector:_copyDisplaySel]) {
        id val = (__bridge_transfer id)((ErhaiCopyDisplayPropFn)objc_msgSend)(
            _client, _copyDisplaySel, kAutoBrightnessMirrorKey, candidates[0]);
        if ([val isKindOfClass:NSNumber.class]) {
            if (outDisplayID) *outDisplayID = candidates[0];
            if (outGlobal) *outGlobal = NO;
            return (NSNumber *)val;
        }
    }
    return nil;
}

- (BOOL)writeAutoBrightness:(BOOL)enabled displayID:(unsigned long long)displayID {
    if (![self ensureClient]) return NO;
    NSNumber *num = enabled ? @YES : @NO;
    if ([_client respondsToSelector:_setDisplaySel]) {
        BOOL ok = ((ErhaiSetDisplayPropFn)objc_msgSend)(
            _client, _setDisplaySel, num, kAutoBrightnessKey, displayID);
        if (ok) return YES;
        os_log_error(_log, "setProperty:%{public}d display=%llu returned NO", enabled, displayID);
    }
    if ([_client respondsToSelector:_setGlobalSel]) {
        return ((ErhaiSetGlobalPropFn)objc_msgSend)(_client, _setGlobalSel, num, kAutoBrightnessKey);
    }
    return NO;
}

- (void)start {
    if (!ErhaiHasVbusSleepBootArg()) return;
    _active = YES;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:kRestoreKey]) {
        unsigned long long displayID = [self targetDisplayID];
        BOOL ok = [self writeAutoBrightness:YES displayID:displayID];
        if (ok) {
            [defaults removeObjectForKey:kRestoreKey];
            [defaults synchronize];
        }
        os_log(_log, "recovered pending auto-brightness restore on launch: display=%llu ok=%{public}d",
               displayID, ok);
    } else {
        os_log(_log, "active (erhai-usb-vbus-sleep=1)");
    }
}

- (void)prepareForSleep {
    if (!_active) return;
    [_restoreTimer invalidate];
    _restoreTimer = nil;
    if (_pendingRestore) return;

    unsigned long long displayID = [self targetDisplayID];
    BOOL usedGlobal = NO;
    NSNumber *cur = [self readAutoBrightnessForDisplay:&displayID usedGlobal:&usedGlobal];
    if (!cur || !cur.boolValue) {
        os_log(_log, "sleep: auto-brightness already off or unreadable (val=%{public}@ display=%llu global=%{public}d)",
               cur, displayID, usedGlobal);
        return;
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:kRestoreKey];
    [defaults synchronize];

    BOOL ok = [self writeAutoBrightness:NO displayID:displayID];
    if (ok) {
        _pendingRestore = YES;
        _savedDisplayID = displayID;
        os_log(_log, "sleep: paused CBAutoBrightnessEnabled (display=%llu global=%{public}d was=%{public}@)", displayID, usedGlobal, cur);
    } else {
        [defaults removeObjectForKey:kRestoreKey];
        [defaults synchronize];
        os_log_error(_log, "sleep: failed to pause auto-brightness (display=%llu)", displayID);
    }
}

- (void)scheduleRestoreAfterWake {
    if (!_active || !_pendingRestore) return;
    [_restoreTimer invalidate];
    __weak typeof(self) weakSelf = self;
    _restoreTimer = [NSTimer timerWithTimeInterval:kWakeRestoreDelay repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf restoreNow:@"wake-timer"];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_restoreTimer forMode:NSRunLoopCommonModes];
    os_log(_log, "wake: scheduled auto-brightness restore in %.1f s (display=%llu)",
           kWakeRestoreDelay, _savedDisplayID);
}

- (void)restoreNow:(NSString *)reason {
    [_restoreTimer invalidate];
    _restoreTimer = nil;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (!_pendingRestore && ![defaults boolForKey:kRestoreKey]) return;
    unsigned long long displayID = _savedDisplayID ?: [self targetDisplayID];
    BOOL ok = [self writeAutoBrightness:YES displayID:displayID];
    if (ok) {
        _pendingRestore = NO;
        [defaults removeObjectForKey:kRestoreKey];
        [defaults synchronize];
    }
    os_log(_log, "restore (%{public}@): auto-brightness on display=%llu ok=%{public}d",
           reason, displayID, ok);
}

- (void)restoreImmediately {
    if (!_active) return;
    [self restoreNow:@"terminate"];
}

@end
