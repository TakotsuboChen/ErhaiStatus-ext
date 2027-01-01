// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "StatusPopoverView.h"
#import "StatusFormat.h"
#include <assert.h>

// Preferences come from the registration domain only, so a run writes nothing to the user's defaults.
static ErhaiPrefStore *store(BOOL expanded, BOOL compute) {
    return [[ErhaiPrefStore alloc] initWithProfileDefaults:@{
        @"ShowPanelCompute": @(compute),
        @"ShowPanelNetwork": @YES,
        @"ShowPanelPower": @YES,
        @"ShowPanelBootSwitch": @YES,
        @"ExpandAllDetails": @(expanded),
    }];
}

// The panel as the profile given with -ProfilePath configures it, with that device's facts in place of this Mac's.
static ErhaiPanelModel *model(ErhaiProfile *profile, ErhaiPrefStore *prefs) {
    ErhaiMetricsCollector *metrics = [[ErhaiMetricsCollector alloc] initWithProfile:profile];
    ErhaiPanelModel *m = [ErhaiPanelModel modelWithProfile:profile metrics:metrics
                                                  controls:ErhaiMakeControls(profile, prefs)];
    m.deviceName = @"Tablet Pro";
    m.macOSLabel = @"macOS 27.2.1";
    m.platformVersion = @"0.14.0";
    m.platformCommit = @"abc1234def";
    m.author = @"author";
    m.kernelRelease = @"25.0.0";
    return m;
}

static ErhaiStatusPopoverController *panel(ErhaiProfile *profile, BOOL expanded) {
    ErhaiPrefStore *prefs = store(expanded, YES);
    ErhaiStatusPopoverController *c = [[ErhaiStatusPopoverController alloc] initWithModel:model(profile, prefs)
                                                                                    store:prefs];
    (void)c.view;
    NSMutableArray *targets = [NSMutableArray array];
    for (ErhaiBootTarget *t in profile.bootSwitch.targets) if (t.button) [targets addObject:t];
    [c updateBootTargets:targets pendingLabel:nil];
    return c;
}

// Which of the CPU, GPU, body and battery temperatures there are, a bit each.
static unsigned gTemps = 0xf;

static void feed(ErhaiStatusPopoverController *c, double totalGiB, double swapGiB, int pressure) {
    const uint64_t gib = 1ULL << 30;
    double history[kErhaiSparklineCap] = { 10, 20, 15, 30, 25, 23 };
    ErhaiCpuSample cpu = { .valid = YES, .totalPercent = 23, .userPercent = 15, .systemPercent = 8 };
    uint64_t total = (uint64_t)(totalGiB * gib);
    ErhaiMemSample mem = { .valid = YES, .totalBytes = total, .usedBytes = total / 1000 * 999,
                           .appBytes = total / 10 * 7, .wiredBytes = total / 10 * 2, .compressedBytes = total / 10,
                           .usedPercent = 99.9 };
    ErhaiPanelDetails d = { .available = ErhaiAvailableClusterFreq | ErhaiAvailableSpeedLimit | ErhaiAvailableGpuFreq,
                            .clusterCount = 2, .cpuTempValid = gTemps & 1, .cpuTempC = 45, .speedLimitValid = YES,
                            .speedLimitPct = 100, .loadValid = YES, .load = { 11.5, 1.2, 0.9 }, .swapValid = YES,
                            .swapUsedBytes = (uint64_t)(swapGiB * gib), .pressureValid = YES,
                            .pressureLevel = pressure, .addressInterface = "en10", .address = "192.168.177.200",
                            .gpuIrqActive = YES, .gpuTempValid = (gTemps >> 1) & 1, .gpuTempC = 105, .skinTempValid = (gTemps >> 2) & 1,
                            .skinTempC = 55, .gpuFreqValid = YES, .gpuMaxMhz = 1100, .gpuLimitMhz = 900,
                            .displayCount = 3, .displays = { { "Built-in Display", 2800, 2000, 144 },
                                                             { "LG UltraFine Display", 5120, 2880, 60 },
                                                             { "ZOWIE XL LCD", 3840, 2160, 144 } },
                            .brightnessValid = YES, .brightnessPct = 100,
                            .storageValid = YES, .storageTotalBytes = 1907 * gib, .storageUsedBytes = 1000 * gib,
                            .drives = { .count = 4, .items = {
                                { .name = "APPLE SSD AP0256Z", .temperatureValid = YES, .celsius = 44,
                                  .healthValid = YES, .healthPct = 100 },
                                { .name = "SAMSUNG MZVL2512HCJQ-00BL2", .temperatureValid = YES, .celsius = 105,
                                  .healthValid = YES, .healthPct = 92,
                                  .usedBytes = 7999 * gib, .totalBytes = 7999 * gib },
                                { .name = "Samsung SSD 990 PRO with Heatsink 4TB", .temperatureValid = YES, .celsius = 105,
                                  .healthValid = YES, .healthPct = 100 },
                                { .name = "SSD", .celsius = 105 } } },
                            .fanCount = 4, .fanRpm = { 4900, 4900, 4900, 4900 },
                            .uptimeSeconds = 99 * 86400 + 23 * 3600 };
    d.clusters[0] = (ErhaiClusterInfo){ .cores = 2, .freqValid = YES, .mhz = 4320, .limitMhz = 4320 };
    d.clusters[1] = (ErhaiClusterInfo){ .cores = 6, .freqValid = YES, .mhz = 3532.8, .limitMhz = 3532.8 };
    ErhaiNetSample net = { .valid = YES, .activeLink = YES, .primaryKind = ErhaiNetLinkWiFi, .primaryInterface = "en0",
                           .rxBytesPerSec = 1258291, .txBytesPerSec = 30720, .totalRxPackets = 123456789,
                           .totalTxPackets = 98765432, .totalErrors = 12345 };
    ErhaiPowerSample p = { .valid = YES, .batteryInstalled = YES, .online = YES, .charging = YES, .percent = 76,
                           .temperatureC = 32, .temperatureValid = (gTemps >> 3) & 1, .timeToFullMin = 125,
                           .adapterDescription = "PD 3.0 USB-C Power Adapter", .healthValid = YES, .healthPct = 100,
                           .cyclesValid = YES, .cycleCount = 1500, .inputMv = 11000, .inputMa = 5900,
                           .inputW = 65, .loadW = 15, .batteryW = 50, .fastCharging = YES };
    [c updateWithCpu:cpu cpuSparkline:history cpuCount:6 memory:mem details:d network:net rxSparkline:history
         txSparkline:history netCount:6 power:p thermalState:NSProcessInfoThermalStateCritical];
}

static unsigned truncated(NSView *view) {
    unsigned n = 0;
    for (NSView *sub in view.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[NSTextField class]]) {
            NSTextField *f = (NSTextField *)sub;
            CGFloat need = [f.cell cellSizeForBounds:NSMakeRect(0, 0, CGFLOAT_MAX, f.frame.size.height)].width;
            if (need > f.frame.size.width + 0.5) {
                fprintf(stderr, "truncated: \"%s\" needs %.1f, has %.1f\n", f.stringValue.UTF8String, need,
                        f.frame.size.width);
                ++n;
            }
        }
        n += truncated(sub);
    }
    return n;
}

static NSTextField *labelNamed(NSView *view, NSString *text) {
    for (NSView *sub in view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]] && [((NSTextField *)sub).stringValue isEqualToString:text]) return (NSTextField *)sub;
    }
    return nil;
}

// Memory of 8 to 128 GiB nearly full, swap up to tens of GiB, every pressure level: no text may be cut off.
static void testNothingTruncated(ErhaiProfile *profile) {
    ErhaiStatusPopoverController *c = panel(profile, YES);
    const double totals[] = { 8, 16, 24, 64, 128 };
    const double swaps[] = { 0, 0.1, 9.96, 45.5, 99.4 };
    const int pressures[] = { 1, 2, 4 };
    unsigned failures = 0;
    for (unsigned t = 0; t < 5; ++t) {
        for (unsigned w = 0; w < 5; ++w) {
            for (unsigned p = 0; p < 3; ++p) {
                feed(c, totals[t], swaps[w], pressures[p]);
                failures += truncated(c.view);
            }
        }
    }
    assert(failures == 0);
}

// A Mac without a profile: the CPU and GPU temperatures in the temperature card, and nothing in the CPU card cut off with two digits in
// both shares.
static void testMacTemperatures(ErhaiProfile *profile) {
    const double history[kErhaiSparklineCap] = { 10, 20 };
    ErhaiCpuSample cpu = { .valid = YES, .totalPercent = 100, .userPercent = 78, .systemPercent = 22 };
    ErhaiPanelDetails d = { .clusterCount = 3, .cpuTempValid = YES, .cpuTempC = 105, .gpuTempValid = YES, .gpuTempC = 61,
                            .fanCount = 2, .fanRpm = { 0, 1000 } };
    for (int expanded = 0; expanded < 2; ++expanded) {
        ErhaiStatusPopoverController *c = panel(profile, expanded);
        [c updateWithCpu:cpu cpuSparkline:history cpuCount:2 memory:(ErhaiMemSample){0} details:d
                 network:(ErhaiNetSample){0} rxSparkline:history txSparkline:history netCount:2
                   power:(ErhaiPowerSample){0} thermalState:NSProcessInfoThermalStateNominal];
        NSView *temps = [c valueForKey:@"tempCard"];
        assert(!temps.hidden && labelNamed(temps, @"105°C") && labelNamed(temps, @"61°C"));
        assert(truncated([c valueForKey:@"cpuCard"]) == 0);
        assert([((NSTextField *)[c valueForKey:@"hwFanRow"]).stringValue isEqualToString:@"0 · 1000 RPM"]);
    }
}

// A drive is a heading with its space, health and temperature indented under it. The Storage row of the startup volume
// goes only when that drive's own rows show its space; a drive without a mounted volume has no space,
// and one that does not answer keeps its rows.
static void testDrives(ErhaiProfile *profile) {
    const double history[kErhaiSparklineCap] = { 0 };
    ErhaiStatusPopoverController *c = panel(profile, YES);
    NSString *storage = NSLocalizedString(@"panel.hw.kv.storage", nil), *health = NSLocalizedString(@"panel.hw.kv.health", nil);
    NSString *temperature = NSLocalizedString(@"panel.hw.kv.temperature", nil);
    ErhaiPanelDetails d = { .storageValid = YES, .storageTotalBytes = 245000000000, .storageUsedBytes = 161000000000,
                            .drives = { .count = 2, .items = {
                                { "APPLE SSD AP0256Z", YES, 44, YES, 100, 161000000000, 245000000000, YES, 1 },
                                { "SAMSUNG MZVL2512HCJQ-00BL2", NO, 0, NO, 0, 0, 0, NO, 2 } } } };
    NSArray *apple = @[@"APPLE SSD AP0256Z", @"", storage, @"161 / 245 GB", health, @"100%", temperature, @"44°C"];
    NSArray *samsung = @[@"SAMSUNG MZVL2512HCJQ-00BL2", @"", health, @"--", temperature, @"--"];
    NSArray *alone = @[storage, @"161 / 245 GB"];
    for (int startup = 1; startup >= 0; --startup) {
        d.drives.items[0].startup = startup;
        [c updateWithCpu:(ErhaiCpuSample){0} cpuSparkline:history cpuCount:2 memory:(ErhaiMemSample){0} details:d
                 network:(ErhaiNetSample){0} rxSparkline:history txSparkline:history netCount:2
                   power:(ErhaiPowerSample){0} thermalState:NSProcessInfoThermalStateNominal];
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        CGFloat heading = 0;
        for (NSTextField *label in ((NSView *)[c valueForKey:@"hwDetail"]).subviews) {
            if (![label isKindOfClass:[NSTextField class]] || label.hidden) continue;
            [texts addObject:label.stringValue];
            if ([label.stringValue isEqualToString:@"APPLE SSD AP0256Z"]) heading = NSMinX(label.frame);
            if ([label.stringValue isEqualToString:health]) assert(NSMinX(label.frame) > heading);
        }
        NSArray *expected = [startup ? @[] : alone arrayByAddingObjectsFromArray:[apple arrayByAddingObjectsFromArray:samsung]];
        NSUInteger at = [texts indexOfObject:expected[0]];
        assert(at != NSNotFound && at + expected.count <= texts.count);
        assert([[texts subarrayWithRange:NSMakeRange(at, expected.count)] isEqual:expected]);
        assert([texts containsObject:storage] && truncated([c valueForKey:@"hwCard"]) == 0);
    }
}

static NSString *keyOf(ErhaiStatusPopoverController *c, NSString *value) {
    NSString *key = nil;
    for (NSTextField *label in ((NSView *)[c valueForKey:@"hwDetail"]).subviews) {
        if (![label isKindOfClass:[NSTextField class]] || label.hidden) continue;
        if ([label.stringValue isEqualToString:value]) return key;
        key = label.stringValue;   // a row's key is added before its value
    }
    return nil;
}

// One display is "Display"; several have a row each under their names, and go back when they are unplugged.
static void testDisplays(ErhaiProfile *profile) {
    const double history[kErhaiSparklineCap] = { 0 };
    ErhaiStatusPopoverController *c = panel(profile, YES);
    NSString *display = NSLocalizedString(@"panel.hw.kv.display", nil);
    ErhaiPanelDetails d = { .displays = { { "ZOWIE XL LCD", 1920, 1080, 144 }, { "S19D300", 1366, 768, 60 } } };
    const unsigned counts[] = { 1, 2, 1, 0 };
    CGFloat heights[4];
    for (unsigned i = 0; i < 4; ++i) {
        d.displayCount = counts[i];
        [c updateWithCpu:(ErhaiCpuSample){0} cpuSparkline:history cpuCount:2 memory:(ErhaiMemSample){0} details:d
                 network:(ErhaiNetSample){0} rxSparkline:history txSparkline:history netCount:2
                   power:(ErhaiPowerSample){0} thermalState:NSProcessInfoThermalStateNominal];
        NSString *first = keyOf(c, @"1920×1080 · 144 Hz"), *second = keyOf(c, @"1366×768 · 60 Hz");
        assert(counts[i] == 0 ? !first : [first isEqualToString:counts[i] > 1 ? @"ZOWIE XL LCD" : display]);
        assert(counts[i] > 1 ? [second isEqualToString:@"S19D300"] : !second);
        assert(truncated([c valueForKey:@"hwCard"]) == 0);
        heights[i] = NSHeight(((NSView *)[c valueForKey:@"hwCard"]).frame);
    }
    assert(heights[1] == heights[0] + 17.0 && heights[2] == heights[0] && heights[3] == heights[0]);
}

static void assertInside(NSView *view, NSView *parent) {
    assert(NSContainsRect(parent.bounds, view.frame));
}

// The visible rows of a card's details stack 17 points apart inside the card.
static void assertRows(NSView *list, NSView *card) {
    if (list.hidden) return;
    assert(NSMaxY(list.frame) <= NSHeight(card.frame));
    NSRect previous = NSZeroRect;
    for (NSView *row in list.subviews) {
        if (row.hidden || ![row isKindOfClass:[NSTextField class]]) continue;
        assertInside(row, list);
        if (!NSIsEmptyRect(previous) && NSMinY(row.frame) != NSMinY(previous)) {
            assert(NSMinY(row.frame) == NSMinY(previous) + 17.0);
        }
        previous = row.frame;
    }
}

// The cards stack 8 points apart across the full width in the order of the panel, the popover fits them, every row
// and button stays inside its card, and the header's pills follow its labels.
static void testLayout(ErhaiProfile *profile) {
    CGFloat collapsedPower = 0;
    for (int expanded = 0; expanded < 2; ++expanded) {
        ErhaiStatusPopoverController *c = panel(profile, expanded);
        feed(c, 16, 0, 1);
        NSMutableArray<NSString *> *order = [@[@"computeRow", @"netCard", @"powerCard", @"tempCard", @"hwCard",
                                               @"expandToggleBtn", @"controlsCard", @"switchCard"] mutableCopy];
        if (!expanded) [order removeObject:@"hwCard"];
        CGFloat y = 0.0;
        for (NSString *name in order) {
            NSView *card = [c valueForKey:name];
            assert(!card.hidden && NSMinX(card.frame) == 0.0 && NSWidth(card.frame) == 336.0);
            assert(NSMinY(card.frame) == (y > 0.0 ? y + 8.0 : 0.0));
            y = NSMaxY(card.frame);
        }
        assert(((NSView *)[c valueForKey:@"hwCard"]).hidden == !expanded);
        assert(NSHeight(((NSView *)[c valueForKey:@"dashboardGroup"]).frame) == y);
        assert(c.preferredContentSize.height == 60.0 + y + 12.0);

        NSView *cpu = [c valueForKey:@"cpuCard"], *mem = [c valueForKey:@"memCard"];
        assert(NSEqualSizes(cpu.frame.size, mem.frame.size) && NSMinX(mem.frame) == NSMaxX(cpu.frame) + 8.0);
        assert(NSHeight(cpu.frame) == NSHeight(((NSView *)[c valueForKey:@"computeRow"]).frame));
        NSView *power = [c valueForKey:@"powerCard"];
        if (!expanded) collapsedPower = NSHeight(power.frame);
        else assert(NSHeight(power.frame) > collapsedPower);
        for (NSArray *pair in @[@[@"cpuDetail", @"cpuCard"], @[@"memDetail", @"memCard"], @[@"netDetail", @"netCard"],
                                @[@"powerDetail", @"powerCard"], @[@"hwDetail", @"hwCard"]]) {
            NSView *list = [c valueForKey:pair[0]], *card = [c valueForKey:pair[1]];
            if (card.hidden) continue;
            assert(list.hidden == !expanded);
            assertRows(list, card);
        }
        for (NSString *name in @[@"tempCard", @"controlsCard", @"switchCard"]) {
            NSView *card = [c valueForKey:name];
            for (NSView *button in card.subviews) {
                if (!button.hidden) assertInside(button, card);
            }
        }

        NSView *title = [c valueForKey:@"titleLabel"], *version = [c valueForKey:@"versionPill"];
        NSView *os = [c valueForKey:@"macOSField"], *author = [c valueForKey:@"authorPill"];
        NSView *more = [c valueForKey:@"moreBtn"];
        assert(NSMinX(version.frame) > NSMaxX(title.frame) && NSMaxX(version.frame) < NSMinX(more.frame));
        assert(NSMinX(author.frame) > NSMaxX(os.frame) && NSMaxX(author.frame) < NSMinX(more.frame));
    }
}

// Every combination of readings: a column for each there is, against the right edge, none for another, and no card without any.
// The card's switch also stops its sources from being read.
static void testTemperatures(ErhaiProfile *profile) {
    ErhaiStatusPopoverController *c = panel(profile, NO);
    NSArray<NSString *> *names = @[@"panel.temp.cpu", @"panel.temp.gpu", @"panel.temp.body", @"panel.temp.battery"];
    NSArray<NSString *> *values = @[@"45°C", @"105°C", @"55°C", @"32°C"];
    NSView *card = [c valueForKey:@"tempCard"];
    for (gTemps = 0; gTemps <= 0xf; ++gTemps) {
        feed(c, 16, 0, 1);
        assert(card.hidden == (gTemps == 0));
        CGFloat right = 324.0;
        for (NSUInteger i = names.count; i-- > 0;) {
            NSTextField *name = labelNamed(card, L(names[i])), *value = labelNamed(card, values[i]);
            BOOL there = (gTemps >> i) & 1;
            assert(name && name.hidden == !there);
            if (!there) continue;
            assert(value && !value.hidden && NSMaxX(name.frame) == right && NSMaxX(value.frame) == right);
            right = NSMinX(name.frame);
        }
        assert(truncated(card) == 0);
    }
    gTemps = 0xf;

    assert([c detailsNeeded] & ErhaiDetailTemps);
    ErhaiPrefStore *off = [[ErhaiPrefStore alloc] initWithProfileDefaults:@{ @"ShowPanelTemps": @NO }];
    ErhaiStatusPopoverController *without = [[ErhaiStatusPopoverController alloc] initWithModel:model(profile, off) store:off];
    (void)without.view;
    feed(without, 16, 0, 1);
    assert(((NSView *)[without valueForKey:@"tempCard"]).hidden && !([without detailsNeeded] & ErhaiDetailTemps));
}

// The buttons a profile's targets have, their text whole in every language, without a space inside Chinese.
static void testBootButtons(ErhaiProfile *profile) {
    ErhaiStatusPopoverController *c = panel(profile, NO);
    NSDictionary<NSString *, NSView *> *buttons = [c valueForKey:@"bootButtons"];
    assert([[NSSet setWithArray:buttons.allKeys] isEqual:([NSSet setWithObjects:@"linux", @"android", @"fastboot", @"menu", nil])]);
    for (NSString *identifier in buttons) {
        NSView *b = buttons[identifier];
        assert([[b valueForKey:@"fittedWidth"] doubleValue] - 2.0 * [[b valueForKey:@"padding"] doubleValue] <= 152.0 - 12.0);
    }
    NSString *menu = [buttons[@"menu"] valueForKey:@"text"];
    assert(([@[@"Restart to Boot Menu", @"重启到启动菜单", @"重啟到啟動選單"] containsObject:menu]));
    assert([[buttons[@"linux"] valueForKey:@"text"] hasSuffix:@" Ubuntu"]);
}

@interface FakeLevelControl : ErhaiControl
@property (nonatomic) NSInteger level;
@end

@implementation FakeLevelControl
@synthesize level = _level;
- (NSString *)identifier { return @"lamp"; }   // beside the profile's own torch
- (NSString *)label { return @"Flashlight"; }
- (NSString *)symbol { return @"flashlight.on.fill"; }
- (NSArray<NSNumber *> *)levels { return @[@100, @300, @600, @1000]; }
- (ErhaiControlState)state { return _level > 0 ? ErhaiControlOn : ErhaiControlOff; }
- (void)turnOnAtLevel:(NSInteger)level { _level = level; }
@end

static NSSegmentedControl *segments(NSView *view) {
    if (view.hidden) return nil;
    if ([view isKindOfClass:[NSSegmentedControl class]]) return (NSSegmentedControl *)view;
    for (NSView *sub in view.subviews) {
        NSSegmentedControl *found = segments(sub);
        if (found) return found;
    }
    return nil;
}

// The levels show only while the control is on and grow the card by their row; the selection follows the level the
// device reports, and is empty at a level that is not offered. A control with one level, the profile's last, is a plain switch.
static void testLevels(ErhaiProfile *profile) {
    FakeLevelControl *torch = [[FakeLevelControl alloc] init];
    ErhaiPrefStore *prefs = store(NO, YES);
    ErhaiPanelModel *m = model(profile, prefs);
    m.controls = [m.controls arrayByAddingObject:torch];
    ErhaiStatusPopoverController *c = [[ErhaiStatusPopoverController alloc] initWithModel:m store:prefs];
    (void)c.view;
    NSView *card = [c valueForKey:@"controlsCard"];
    CGFloat off = NSHeight(card.frame);
    assert(!segments(card));
    assert([[NSSet setWithArray:[[c valueForKey:@"levelRows"] allKeys]] isEqual:([NSSet setWithObjects:@"torch", @"lamp", nil])]);

    torch.level = 600;
    [c updateControls];
    NSSegmentedControl *choice = segments(card);
    assert(choice && choice.segmentCount == 4 && choice.selectedSegment == 2);
    assert(NSHeight(card.frame) > off && truncated(card) == 0);
    for (NSView *view in card.subviews) if (!view.hidden) assertInside(view, card);

    torch.level = 500;
    [c updateControls];
    assert(choice.selectedSegment == -1);

    choice.selectedSegment = 0;
    [NSApp sendAction:choice.action to:choice.target from:choice];
    assert(torch.level == 100);

    torch.level = 0;
    [c updateControls];
    assert(!segments(card) && NSHeight(card.frame) == off);
}

// Low logical screen heights (e.g. visibleFrame 840 pt in Issue #4) cap the popover height, keep the header
// pinned above the scroll view, preserve/clamp scroll position across real relayouts, and disable scrolling once content fits.
static void testMaxHeightAndScroll(ErhaiProfile *profile) {
    assert(ErhaiPopoverMaxHeightForVisibleHeight(0.0) == 0.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(-100.0) == 0.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(NAN) == 0.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(INFINITY) == 0.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(0.5) == 0.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(840.0) == 792.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(960.0) == 912.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(160.0) == 160.0);
    assert(ErhaiPopoverMaxHeightForVisibleHeight(200.0) == 180.0);

    FakeLevelControl *torch = [[FakeLevelControl alloc] init];
    torch.level = 600;
    ErhaiPrefStore *prefs = store(YES, YES);
    ErhaiPanelModel *m = model(profile, prefs);
    m.controls = [m.controls arrayByAddingObject:torch];
    ErhaiStatusPopoverController *c = [[ErhaiStatusPopoverController alloc] initWithModel:m store:prefs];
    NSPopover *popover = [[NSPopover alloc] init];
    popover.contentViewController = c;
    c.owningPopover = popover;
    NSView *root = c.view;
    feed(c, 16, 0, 1);

    CGFloat fullHeight = c.preferredContentSize.height;
    assert(fullHeight > 840.0);
    NSScrollView *scroll = [c valueForKey:@"bodyScrollView"];
    NSView *doc = scroll.documentView;
    NSView *header = [c valueForKey:@"headerRow"];
    NSView *container = [c valueForKey:@"container"];
    assert(header.superview == container && !scroll.hasVerticalScroller);

    // Non-zero NSPopover-assigned origin on root view must stay untouched when maxContentHeight resizes popover.
    [root setFrameOrigin:NSMakePoint(13.0, 9.0)];
    NSRect beforeCap = root.frame;
    CGFloat maxH = ErhaiPopoverMaxHeightForVisibleHeight(840.0);
    assert(maxH == 792.0);
    c.maxContentHeight = maxH;
    assert(c.preferredContentSize.height == maxH);
    assert(popover.contentSize.height == maxH);
    assert(NSEqualPoints(root.frame.origin, beforeCap.origin));
    assert(NSEqualSizes(root.frame.size, beforeCap.size));
    assert(header.superview == container && NSMinY(header.frame) == 12.0);
    assert(scroll.hasVerticalScroller);
    assert(NSEqualRects(scroll.frame, NSMakeRect(0.0, 60.0, 360.0, maxH - 60.0)));
    assert(NSHeight(doc.frame) == fullHeight - 60.0);
    assert(truncated(c.view) == 0);

    // Trigger a real relayout while scrolled: torch on -> off shrinks docH by one level row (32 pt),
    // keeping an in-range offset intact and clamping a bottom offset to the new maxScrollY.
    [scroll.contentView scrollToPoint:NSMakePoint(0.0, 40.0)];
    [scroll reflectScrolledClipView:scroll.contentView];
    torch.level = 0;
    [c updateControls];
    CGFloat docAfterShrink = NSHeight(doc.frame);
    assert(docAfterShrink < fullHeight - 60.0);
    assert(fabs(scroll.contentView.bounds.origin.y - 40.0) < 0.5);

    torch.level = 600;
    [c updateControls];
    CGFloat maxScrollWithRow = MAX(0.0, NSHeight(doc.frame) - NSHeight(scroll.frame));
    assert(maxScrollWithRow > 32.0);
    [scroll.contentView scrollToPoint:NSMakePoint(0.0, maxScrollWithRow)];
    [scroll reflectScrolledClipView:scroll.contentView];
    torch.level = 0;
    [c updateControls];
    CGFloat maxScrollWithoutRow = MAX(0.0, NSHeight(doc.frame) - NSHeight(scroll.frame));
    assert(maxScrollWithoutRow < maxScrollWithRow);
    assert(fabs(scroll.contentView.bounds.origin.y - maxScrollWithoutRow) < 0.5);

    // Customize mode resets scroll to the top and scrolls when capped shorter than its height.
    c.customizeMode = YES;
    assert(fabs(scroll.contentView.bounds.origin.y) == 0.0);
    c.maxContentHeight = 400.0;
    assert(scroll.hasVerticalScroller && c.preferredContentSize.height == 400.0);
    c.customizeMode = NO;

    // updateMaxHeightForScreen:nil clears maxContentHeight back to 0 (unconstrained).
    [c updateMaxHeightForScreen:nil];
    assert(c.maxContentHeight == 0.0 && !scroll.hasVerticalScroller);
    assert(scroll.contentView.bounds.origin.y == 0.0);

    // INFINITY / NAN clamp to 0 without sticking.
    c.maxContentHeight = INFINITY;
    assert(c.maxContentHeight == 0.0);
    c.maxContentHeight = NAN;
    assert(c.maxContentHeight == 0.0);

    // Standalone controller (owningPopover == nil) resizes its effect view directly.
    ErhaiStatusPopoverController *standalone = [[ErhaiStatusPopoverController alloc] initWithModel:m store:prefs];
    (void)standalone.view;
    feed(standalone, 16, 0, 1);
    standalone.maxContentHeight = 400.0;
    assert(standalone.preferredContentSize.height == 400.0);
    assert(NSHeight(standalone.view.frame) == 400.0);
    standalone.maxContentHeight = 0.0;
    assert(NSHeight(standalone.view.frame) == standalone.preferredContentSize.height);
    assert(standalone.snapshotPNG.length > 0);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        // Run with -ProfilePath naming a profile with a boot switch and controls, and the localizations beside the binary.
        assert(![NSLocalizedString(@"panel.cpu.title", nil) isEqualToString:@"panel.cpu.title"]);
        ErhaiProfile *profile = [ErhaiProfile load];
        assert(profile.bootSwitch && profile.controls.count == 4);
        assert([profile.controls[2].levels isEqual:(@[@100, @300, @600, @1000])] && [profile.controls[3].levels isEqual:@[@1]]);

        ErhaiPrefStore *prefs = store(NO, YES);
        ErhaiStatusPopoverController *controller = [[ErhaiStatusPopoverController alloc]
            initWithModel:model(profile, prefs) store:prefs];
        NSView *root = controller.view;
        NSView *container = root.subviews.firstObject;
        NSSize dashboard = root.frame.size;
        controller.customizeMode = YES;

        // Stand in for the origin assigned by NSPopover after the mode switch.
        [root setFrameOrigin:NSMakePoint(13, 9)];
        NSRect customize = root.frame;
        assert(!NSEqualSizes(customize.size, dashboard));
        [controller prefsChanged];
        assert(NSEqualRects(root.frame, customize));
        assert(NSEqualRects(container.frame, root.bounds));

        controller.customizeMode = NO;
        assert(NSEqualSizes(root.frame.size, dashboard));
        assert(NSEqualPoints(root.frame.origin, customize.origin));
        assert(NSEqualRects(container.frame, root.bounds));

        // When hosted in an NSPopover, relayout must drive NSPopover.contentSize without
        // mutating the content view frame directly (which prevents NSPopover from growing
        // its window when expanding details and clips the top).
        NSPopover *popover = [[NSPopover alloc] init];
        ErhaiStatusPopoverController *hosted = [[ErhaiStatusPopoverController alloc] initWithModel:model(profile, prefs)
                                                                                             store:prefs];
        popover.contentViewController = hosted;
        hosted.owningPopover = popover;
        NSView *hostedRoot = hosted.view;
        NSSize collapsed = hosted.preferredContentSize;
        assert(NSEqualSizes(popover.contentSize, collapsed));
        [hostedRoot setFrameOrigin:NSMakePoint(13, 9)];
        NSRect beforeExpand = hostedRoot.frame;
        hosted.expanded = YES;
        assert(hosted.preferredContentSize.height > collapsed.height);
        assert(NSEqualSizes(popover.contentSize, hosted.preferredContentSize));
        assert(NSEqualPoints(hostedRoot.frame.origin, beforeExpand.origin));
        assert(NSEqualSizes(hostedRoot.frame.size, beforeExpand.size));

        testNothingTruncated(profile);
        testMacTemperatures(profile);
        testDrives(profile);
        testDisplays(profile);
        testLayout(profile);
        testTemperatures(profile);
        testBootButtons(profile);
        testLevels(profile);
        testMaxHeightAndScroll(profile);
    }
    return 0;
}
