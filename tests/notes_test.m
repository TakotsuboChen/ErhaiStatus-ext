// SPDX-License-Identifier: BSD-2-Clause-Patent
// The page of the release notes window: what it shows of GitHub's releases, in which language, and what it links to.
#import "StatusFormat.h"
#import "UpdateChecker.h"
#import <assert.h>

@interface ErhaiUpdateController (Test)
- (void)handleReleasesJSON:(NSArray *)json;
- (NSString *)page;
@end

static BOOL has(NSString *page, NSString *text) { return [page containsString:text]; }

static NSDictionary *release(NSString *version, NSString *body) {
    return @{ @"tag_name": [@"v" stringByAppendingString:version], @"name": [@"Name <" stringByAppendingFormat:@"%@>", version],
              @"body_html": body, @"draft": @NO };
}

int main(void) {
    @autoreleasepool {
        ErhaiUpdateController *c = [[ErhaiUpdateController alloc] initWithRepository:@"someone/project" currentVersion:@"1.1.0"
                                                                                hint:@"" upgradeURL:nil];
        ErhaiProfile *profile = [ErhaiProfile load];   // -ProfilePath, the example
        assert(profile.platformLinks.count == 1);
        c.links = profile.platformLinks;
        BOOL zh = [NSBundle.mainBundle.preferredLocalizations.firstObject hasPrefix:@"zh"];

        [c handleReleasesJSON:nil];
        assert(c.state == ErhaiUpdateStateFailed && has([c page], @"GitHub Releases"));

        NSString *both = @"<h2>中文</h2>\n<table><tr><td>表格</td></tr></table>\n<h2>English</h2>\n<p><img src=\"https://a/b.png\"></p>";
        [c handleReleasesJSON:@[release(@"1.2.0", both), release(@"1.3.0", @"<p>one language</p>"), release(@"1.0.0", @"<p>older</p>")]];
        NSString *page = [c page];
        assert(c.state == ErhaiUpdateStateAvailable && [c.latestAvailableVersion isEqualToString:@"1.3.0"]);
        assert(has(page, [NSString stringWithFormat:L(@"changelog.line"), L(@"changelog.author"), @"someone"]));
        assert(has(page, @"<a href=\"https://github.com/someone/project\">github.com/someone/project</a>"));
        assert(has(page, [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", c.links[0].url, c.links[0].text]));
        assert([page rangeOfString:@"Name &lt;1.3.0&gt;"].location < [page rangeOfString:@"Name &lt;1.2.0&gt;"].location);
        assert(has(page, @"one language") && !has(page, @"older"));
        assert(has(page, @"<td>表格</td>") == zh && has(page, @"<img src=\"https://a/b.png\">") == !zh);

        [c handleReleasesJSON:@[release(@"1.1.0", @"")]];
        assert(c.state == ErhaiUpdateStateUpToDate && has([c page], @"Name &lt;1.1.0&gt;"));
    }
    return 0;
}
