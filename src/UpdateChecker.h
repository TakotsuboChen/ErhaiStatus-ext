// SPDX-License-Identifier: BSD-2-Clause-Patent
// Privacy-preserving GitHub Releases update checker and release notes panel, one per project.
#import "Profile.h"
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ErhaiUpdateState) {
    ErhaiUpdateStateIdle = 0,
    ErhaiUpdateStateChecking,
    ErhaiUpdateStateUpToDate,
    ErhaiUpdateStateAvailable,
    ErhaiUpdateStateFailed,
};

@interface ErhaiUpdateController : NSObject

@property (nonatomic, readonly) ErhaiUpdateState state;
@property (nonatomic) BOOL includePrereleases;
@property (nonatomic, readonly, copy, nullable) NSString *latestAvailableVersion;
@property (nonatomic, copy, nullable) void (^onStateChange)(void);
// Updates to the newest release. While it is set and there is one, the panel offers it. Set before the panel shows.
@property (nonatomic, copy, nullable) void (^onUpdate)(void);
// The project's other pages, after its author and address. Set before the panel shows.
@property (nonatomic, copy) NSArray<ErhaiLink *> *links;
// The line above the panel's buttons.
@property (nonatomic, copy) NSString *hint;
// What onUpdate has downloaded, 0 to 1, shown in place of the hint; nil when it does not run.
@property (nonatomic, nullable) NSNumber *progress;

// repository is "owner/repo"; a development build, without a version, has no updater.
- (instancetype)initWithRepository:(NSString *)repository
                    currentVersion:(NSString *)currentVersion
                              hint:(NSString *)hint
                        upgradeURL:(nullable NSURL *)upgradeURL;
- (void)checkIfDue;
- (void)checkNow;
- (void)showChangelogPanel;

@end

NS_ASSUME_NONNULL_END
