// SPDX-License-Identifier: BSD-2-Clause-Patent
// GitHub Releases update checker and release notes panel. GitHub renders the notes, a web view without scripts shows them.
// Uses an ephemeral NSURLSession with fixed, non-identifying headers and no cookies or disk cache.
#import "UpdateChecker.h"
#import "ErhaiVersion.h"
#import "StatusFormat.h"
#import <WebKit/WebKit.h>

static const NSTimeInterval kAutoCheckIntervalSec = 86400.0;

@interface ErhaiReleaseEntry : NSObject
@property (nonatomic, copy) NSString *tagName;
@property (nonatomic, copy) NSString *displayVersion;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, copy) NSString *htmlURL;
@property (nonatomic) BOOL prerelease;
@end

static NSString *releaseHeading(ErhaiReleaseEntry *r) {
    NSString *title = r.name.length > 0 ? r.name : r.tagName;
    return r.prerelease ? [NSString stringWithFormat:@"%@ %@", title, L(@"changelog.prereleaseTag")] : title;
}

static NSString *stripLeadingV(NSString *tag) {
    if (tag.length > 1 && ([tag hasPrefix:@"v"] || [tag hasPrefix:@"V"])) {
        return [tag substringFromIndex:1];
    }
    return tag;
}

static NSString *escaped(NSString *text) {
    return CFBridgingRelease(CFXMLCreateStringByEscapingEntities(NULL, (__bridge CFStringRef)text, NULL));
}

// Notes that have a Chinese and an English part, each under its heading: the one for the app's language.
static NSString *inAppLanguage(NSString *html) {
    NSRange zh = [html rangeOfString:@"<h2>中文</h2>"], en = [html rangeOfString:@"<h2>English</h2>"];
    if (zh.location == NSNotFound || en.location == NSNotFound || en.location < zh.location) return html;
    return [NSBundle.mainBundle.preferredLocalizations.firstObject hasPrefix:@"zh"]
        ? [html substringWithRange:NSMakeRange(NSMaxRange(zh), en.location - NSMaxRange(zh))]
        : [html substringFromIndex:NSMaxRange(en)];
}

static NSString *const kPageStyle =
    @":root{color-scheme:light dark}"
     "body{font:13px/1.6 -apple-system;margin:0;padding:16px 20px 20px;color:-apple-system-label;"
     "background:-apple-system-text-background;overflow-wrap:break-word}"
     "header{padding-bottom:12px;border-bottom:1px solid -apple-system-separator;color:-apple-system-secondary-label}"
     "h2{font-size:17px;margin:20px 0 8px}h3{font-size:14px;margin:18px 0 6px}"
     "p{margin:8px 0}ul,ol{margin:8px 0;padding-left:20px}li{margin:4px 0}"
     "a{color:-apple-system-blue;text-decoration:none}a:hover{text-decoration:underline}"
     "code{font:12px ui-monospace;background:-apple-system-quaternary-label;border-radius:4px;padding:1px 4px}"
     "pre{overflow-x:auto}hr{border:0;border-top:1px solid -apple-system-separator;margin:20px 0}"
     "table{border-collapse:collapse;margin:10px 0;max-width:100%}"
     "th,td{padding:5px 12px;border:1px solid -apple-system-separator}th{font-weight:600}"
     "img{max-width:100%;height:auto;border-radius:8px}";

@implementation ErhaiReleaseEntry
@end

@interface ErhaiUpdateController () <WKNavigationDelegate, NSWindowDelegate>
@end

@implementation ErhaiUpdateController {
    NSString *_repository;
    NSString *_currentVersion;
    NSURL *_upgradeURL;
    NSString *_releasesURL;
    NSString *_endpoint;
    NSString *_lastCheckKey;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NSArray<ErhaiReleaseEntry *> *_newerReleases;
    ErhaiReleaseEntry *_currentRelease;
    NSString *_latestReleaseURL;
    BOOL _hasFetched;

    NSPanel *_panel;
    WKWebView *_webView;
    NSTextField *_hintLabel;
    NSProgressIndicator *_progressBar;
    NSButton *_updateButton;
}

- (instancetype)initWithRepository:(NSString *)repository
                    currentVersion:(NSString *)currentVersion
                              hint:(NSString *)hint
                        upgradeURL:(NSURL *)upgradeURL {
    self = [super init];
    if (!self) return nil;
    _repository = [repository copy];
    _currentVersion = [currentVersion copy];
    _hint = [hint copy];
    _upgradeURL = [upgradeURL copy];
    _releasesURL = [NSString stringWithFormat:@"https://github.com/%@/releases", repository];
    _endpoint = [NSString stringWithFormat:@"https://api.github.com/repos/%@/releases?per_page=10", repository];
    _lastCheckKey = [@"LastUpdateCheck." stringByAppendingString:repository];
    _state = ErhaiUpdateStateIdle;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.URLCache = nil;
    cfg.HTTPCookieStorage = nil;
    cfg.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    cfg.HTTPShouldSetCookies = NO;
    cfg.URLCredentialStorage = nil;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    cfg.HTTPAdditionalHeaders = @{
        @"Accept": @"application/vnd.github.html+json",
        @"User-Agent": NSProcessInfo.processInfo.processName,
        @"Accept-Language": @"en",
    };
    _session = [NSURLSession sessionWithConfiguration:cfg];
    return self;
}

- (void)dealloc {
    [_session invalidateAndCancel];
}

- (NSString *)latestAvailableVersion {
    return _newerReleases.firstObject.displayVersion;
}

- (void)setIncludePrereleases:(BOOL)includePrereleases {
    if (_includePrereleases == includePrereleases) return;
    BOOL hadState = _hasFetched || _task != nil || _state != ErhaiUpdateStateIdle;
    _includePrereleases = includePrereleases;
    if (!hadState) return;
    _hasFetched = NO;
    _newerReleases = @[];
    _currentRelease = nil;
    _latestReleaseURL = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:_lastCheckKey];
    if (_task) {
        [_task cancel];
        _task = nil;
    }
    [self setState:ErhaiUpdateStateIdle];
}

- (void)setState:(ErhaiUpdateState)state {
    _state = state;
    if (self.onStateChange) self.onStateChange();
    if (_panel.visible) [self refreshPanelText];
}

- (void)checkIfDue {
    if (_state == ErhaiUpdateStateChecking) return;
    double last = [[NSUserDefaults standardUserDefaults] doubleForKey:_lastCheckKey];
    double now = [[NSDate date] timeIntervalSince1970];
    if (last > 0 && (now - last) < kAutoCheckIntervalSec) return;
    [self checkNow];
}

- (void)checkNow {
    if (_state == ErhaiUpdateStateChecking) return;
    [self setState:ErhaiUpdateStateChecking];

    NSURL *url = [NSURL URLWithString:_endpoint];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    req.HTTPShouldHandleCookies = NO;

    __weak typeof(self) weakSelf = self;
    __block __weak NSURLSessionDataTask *weakTask = nil;
    NSURLSessionDataTask *task = [_session dataTaskWithRequest:req
                           completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error && error.code == NSURLErrorCancelled) return;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSArray *json = nil;
        if (!error && http.statusCode == 200 && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSArray class]]) json = (NSArray *)obj;
        }
        if (!json) NSLog(@"Release check failed: %@ (HTTP %ld)", error ?: @"unexpected response", (long)http.statusCode);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(self) strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_task != weakTask) return;
            [strongSelf handleReleasesJSON:json];
        });
    }];
    weakTask = task;
    _task = task;
    [_task resume];
}

- (void)handleReleasesJSON:(NSArray *)json {
    _task = nil;
    if (!json) {
        [self setState:ErhaiUpdateStateFailed];
        return;
    }

    const char *curCStr = _currentVersion.UTF8String;
    NSMutableArray<ErhaiReleaseEntry *> *newer = [NSMutableArray array];
    ErhaiReleaseEntry *currentMatch = nil;

    for (id item in json) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dict = (NSDictionary *)item;
        if ([dict[@"draft"] isKindOfClass:[NSNumber class]] && [dict[@"draft"] boolValue]) continue;
        BOOL isPrerelease = [dict[@"prerelease"] isKindOfClass:[NSNumber class]] && [dict[@"prerelease"] boolValue];
        if (isPrerelease && !_includePrereleases) continue;
        NSString *tag = [dict[@"tag_name"] isKindOfClass:[NSString class]] ? dict[@"tag_name"] : nil;
        if (tag.length == 0) continue;

        ErhaiReleaseEntry *entry = [[ErhaiReleaseEntry alloc] init];
        entry.tagName = tag;
        entry.displayVersion = stripLeadingV(tag);
        entry.name = [dict[@"name"] isKindOfClass:[NSString class]] ? dict[@"name"] : tag;
        entry.body = [dict[@"body_html"] isKindOfClass:[NSString class]] ? dict[@"body_html"] : @"";
        entry.htmlURL = [dict[@"html_url"] isKindOfClass:[NSString class]] ? dict[@"html_url"] : _releasesURL;
        entry.prerelease = isPrerelease;

        bool ok = false;
        int cmp = erhai_version_compare_strings(tag.UTF8String, curCStr, &ok);
        if (!ok) continue;
        if (cmp > 0) {
            [newer addObject:entry];
        } else if (cmp == 0 && !currentMatch) {
            currentMatch = entry;
        }
    }

    [newer sortUsingComparator:^NSComparisonResult(ErhaiReleaseEntry *a, ErhaiReleaseEntry *b) {
        bool ok = false;
        int cmp = erhai_version_compare_strings(a.tagName.UTF8String, b.tagName.UTF8String, &ok);
        if (!ok || cmp == 0) return NSOrderedSame;
        return cmp > 0 ? NSOrderedAscending : NSOrderedDescending;
    }];

    _newerReleases = newer;
    _currentRelease = currentMatch;
    _latestReleaseURL = newer.firstObject.htmlURL ?: currentMatch.htmlURL ?: _releasesURL;
    _hasFetched = YES;
    [[NSUserDefaults standardUserDefaults] setDouble:[[NSDate date] timeIntervalSince1970]
                                              forKey:_lastCheckKey];

    [self setState:newer.count > 0 ? ErhaiUpdateStateAvailable : ErhaiUpdateStateUpToDate];
}

- (void)ensurePanel {
    if (_panel) return;
    NSRect frame = NSMakeRect(0, 0, 680, 620);
    _panel = [[NSPanel alloc] initWithContentRect:frame
                                        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                   NSWindowStyleMaskResizable)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    _panel.title = [NSString stringWithFormat:L(@"changelog.title"), _repository.lastPathComponent];
    _panel.minSize = NSMakeSize(420, 320);
    _panel.releasedWhenClosed = NO;
    _panel.delegate = self;
    _panel.hidesOnDeactivate = NO;   // it shows the download, which starts with a dialog of another application

    NSView *root = _panel.contentView;
    const CGFloat footerH = 68.0;

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    configuration.defaultWebpagePreferences.allowsContentJavaScript = NO;
    _webView = [[WKWebView alloc] initWithFrame:NSMakeRect(0, footerH, frame.size.width, frame.size.height - footerH)
                                  configuration:configuration];
    _webView.navigationDelegate = self;
    _webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:_webView];

    NSBox *sep = [[NSBox alloc] initWithFrame:NSMakeRect(0, footerH - 1.0, frame.size.width, 1.0)];
    sep.boxType = NSBoxSeparator;
    sep.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [root addSubview:sep];

    _hintLabel = [NSTextField labelWithString:@""];
    _hintLabel.font = [NSFont systemFontOfSize:12.0];
    _hintLabel.textColor = [NSColor secondaryLabelColor];
    _hintLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _hintLabel.frame = NSMakeRect(16, 40, frame.size.width - 32, 18);
    _hintLabel.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [root addSubview:_hintLabel];

    _progressBar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(frame.size.width - 16 - 200, 41, 200, 16)];
    _progressBar.style = NSProgressIndicatorStyleBar;
    _progressBar.indeterminate = NO;
    _progressBar.maxValue = 1.0;
    _progressBar.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    [root addSubview:_progressBar];

    CGFloat buttonX = 16;
    if (_upgradeURL) {
        NSButton *guideBtn = [NSButton buttonWithTitle:L(@"changelog.upgradeGuide")
                                                target:self
                                                action:@selector(openUpgradeGuide:)];
        guideBtn.bezelStyle = NSBezelStyleRounded;
        [guideBtn sizeToFit];
        guideBtn.frame = NSMakeRect(buttonX, 10, guideBtn.frame.size.width + 8, 24);
        guideBtn.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
        [root addSubview:guideBtn];
        buttonX = NSMaxX(guideBtn.frame) + 8;
    }

    NSButton *releasesBtn = [NSButton buttonWithTitle:L(@"changelog.releasesPage")
                                               target:self
                                               action:@selector(openReleasesPage:)];
    releasesBtn.bezelStyle = NSBezelStyleRounded;
    [releasesBtn sizeToFit];
    releasesBtn.frame = NSMakeRect(buttonX, 10, releasesBtn.frame.size.width + 8, 24);
    releasesBtn.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [root addSubview:releasesBtn];

    if (self.onUpdate) {
        _updateButton = [NSButton buttonWithTitle:L(@"changelog.update") target:self action:@selector(update:)];
        _updateButton.bezelStyle = NSBezelStyleRounded;
        _updateButton.keyEquivalent = @"\r";
        [_updateButton sizeToFit];
        const CGFloat width = _updateButton.frame.size.width + 8;
        _updateButton.frame = NSMakeRect(frame.size.width - 16 - width, 10, width, 24);
        _updateButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
        [root addSubview:_updateButton];
        _panel.minSize = NSMakeSize(MAX(_panel.minSize.width, NSMaxX(releasesBtn.frame) + 8 + width + 16), _panel.minSize.height);
    }

    [_panel center];
}

- (void)setHint:(NSString *)hint {
    _hint = [hint copy];
    [self refreshFooter];
}

- (void)setProgress:(NSNumber *)progress {
    _progress = progress;
    [self refreshFooter];
}

- (void)refreshFooter {
    _hintLabel.stringValue = _progress ? [NSString stringWithFormat:L(@"changelog.downloading"), (int)(_progress.doubleValue * 100.0)]
                                       : _hint;
    _progressBar.hidden = _progress == nil;
    _progressBar.doubleValue = _progress.doubleValue;
    _updateButton.hidden = _newerReleases.count == 0;
    _updateButton.enabled = _progress == nil;
}

- (NSString *)notes {
    if (_state == ErhaiUpdateStateChecking && !_hasFetched) return [NSString stringWithFormat:@"<p>%@</p>", L(@"changelog.loading")];
    NSArray<ErhaiReleaseEntry *> *releases = _newerReleases.count ? _newerReleases : _currentRelease ? @[_currentRelease] : @[];
    NSMutableString *notes = [NSMutableString string];
    for (ErhaiReleaseEntry *r in releases) {
        [notes appendFormat:@"<h2>%@</h2>", escaped(releaseHeading(r))];
        if (r.body.length) [notes appendString:inAppLanguage(r.body)];
        else [notes appendFormat:@"<p>%@</p>", L(@"changelog.emptyBody")];
    }
    if (notes.length) return notes;
    return [NSString stringWithFormat:@"<p>%@</p>", _state == ErhaiUpdateStateFailed ? L(@"changelog.fetchFailed")
                                                    : [NSString stringWithFormat:L(@"changelog.notFoundForVersion"), escaped(_currentVersion)]];
}

// The title names the project; above the notes stand its author, its address and the links its profile adds, a line each.
- (NSString *)page {
    NSString *address = [@"github.com/" stringByAppendingString:_repository];
    NSMutableString *about = [NSMutableString string];
    void (^line)(NSString *, NSString *) = ^(NSString *label, NSString *value) {
        [about appendFormat:@"<div>%@</div>", [NSString stringWithFormat:L(@"changelog.line"), escaped(label), value]];
    };
    NSString *(^anchor)(NSString *, NSString *) = ^(NSString *url, NSString *text) {
        return [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", escaped(url), escaped(text)];
    };
    line(L(@"changelog.author"), escaped(_repository.stringByDeletingLastPathComponent));
    line(L(@"changelog.address"), anchor([@"https://" stringByAppendingString:address], address));
    for (ErhaiLink *link in self.links) line(link.label, anchor(link.url.absoluteString, link.text));
    return [NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><style>%@</style><header>%@</header>%@",
                                      kPageStyle, about, [self notes]];
}

- (void)refreshPanelText {
    [self refreshFooter];
    [_webView loadHTMLString:[self page] baseURL:nil];
}

// A link opens in the browser; the panel shows its own page only.
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    (void)webView;
    BOOL own = [action.request.URL.scheme isEqualToString:@"about"];
    if (!own && action.navigationType == WKNavigationTypeLinkActivated) [[NSWorkspace sharedWorkspace] openURL:action.request.URL];
    decisionHandler(own ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

// The web view's processes go with it.
- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    _webView = nil;
    _hintLabel = nil;
    _progressBar = nil;
    _updateButton = nil;
    _panel = nil;
}

- (void)showChangelogPanel {
    [self ensurePanel];
    if (!_hasFetched && _state != ErhaiUpdateStateChecking) {
        [self checkNow];
    }
    [self refreshPanelText];
    [_panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)openUpgradeGuide:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:_upgradeURL];
}

- (void)update:(id)sender {
    (void)sender;
    self.onUpdate();
}

- (void)openReleasesPage:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:_latestReleaseURL ?: _releasesURL];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

@end
