// Google Maps laid over the window, where the lawyer picks their firm. Only the address of the page
// they end up on is read, never what's in it. The firm's name, address and photo then come from the
// preview Google offers for that link, which is what Messages shows for it too.
#import <AppKit/AppKit.h>
#import <LinkPresentation/LinkPresentation.h>
#import "page.h"

extern void *blood_mac_nswindow(uint64_t host);

static bool is_google(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    return [url.scheme isEqualToString:@"https"] && ([host isEqualToString:@"google.com"] || [host hasSuffix:@".google.com"]);
}

@interface MapsPage : NSObject <WKNavigationDelegate>
@property(nonatomic, strong) WKWebView *view;
@property(nonatomic) bool failed;
@end

@implementation MapsPage

// A firm's website or anything else off Google Maps has no place here.
- (void)webView:(WKWebView *)view
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    bool inside = action.targetFrame && !action.targetFrame.isMainFrame;
    NSURL *url = action.request.URL;
    bool ours = is_google(url) && ([url.path hasPrefix:@"/maps"] || [url.host hasPrefix:@"consent."]);
    decide(inside || (action.targetFrame && ours) ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) self.failed = true;
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)view { self.failed = true; }

@end

static MapsPage *maps;

void legal_maps_show(uint64_t host, double x, double y, double w, double h) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        if (!window) return;
        NSView *root = window.contentView;
        NSRect frame = NSMakeRect(x, root.isFlipped ? y : root.bounds.size.height - y - h, w, h);
        if (!maps) {
            maps = [MapsPage new];
            WKWebViewConfiguration *setup = [WKWebViewConfiguration new];
            setup.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
            maps.view = [[PaperView alloc] initWithFrame:frame configuration:setup];
            maps.view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            maps.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            maps.view.navigationDelegate = maps;
            // All of Nepal.
            [maps.view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://www.google.com/maps/@28.2,84.0,7z"]]];
        }
        if (maps.view.superview != root) [root addSubview:maps.view];
        if (!NSEqualRects(maps.view.frame, frame)) maps.view.frame = frame;
        maps.view.hidden = maps.failed;
    }
}

void legal_maps_hide(void) {
    @autoreleasepool {
        if (!maps) return;
        legal_refocus(maps.view.window, maps.view);
        [maps.view stopLoading];
        [maps.view removeFromSuperview];
        maps = nil;
    }
}

static uint64_t put(NSString *what, uint8_t *out, size_t room) {
    NSData *bytes = [what dataUsingEncoding:NSUTF8StringEncoding];
    if (bytes.length > room) return 0;
    memcpy(out, bytes.bytes, bytes.length);
    return bytes.length;
}

// The address of the page Google Maps is on, `!` if it couldn't be reached, or nothing.
uint64_t legal_maps_address(uint8_t *out, size_t room) {
    @autoreleasepool {
        if (maps.failed) return put(@"!", out, room);
        NSURL *url = maps.view.URL;
        return url && is_google(url) ? put(url.absoluteString, out, room) : 0;
    }
}

// MARK: The preview

static LPMetadataProvider *asking;
static NSString *answer;

static void finish(LPMetadataProvider *who, NSString *title) {
    if (who != asking) return;
    asking = nil;
    answer = [@"=" stringByAppendingString:title ?: @""];
}

// Asks for the preview of `link`. Its photo is written to `path`.
void legal_preview_start(const uint8_t *link, size_t link_len, const uint8_t *path, size_t path_len) {
    @autoreleasepool {
        NSURL *url = [NSURL URLWithString:[[NSString alloc] initWithBytes:link length:link_len encoding:NSUTF8StringEncoding] ?: @""];
        NSString *to = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        [asking cancel];
        answer = nil;
        LPMetadataProvider *who = asking = [LPMetadataProvider new];
        who.timeout = 20;
        if (!url || !is_google(url) || !to) return finish(who, nil);
        [who startFetchingMetadataForURL:url completionHandler:^(LPLinkMetadata *found, NSError *error) {
            NSString *title = found.title;
            NSItemProvider *image = found.imageProvider;
            if (!image) {
                dispatch_async(dispatch_get_main_queue(), ^{ finish(who, title); });
                return;
            }
            [image loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *data, NSError *problem) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (who == asking) [data writeToFile:to atomically:YES];
                    finish(who, title);
                });
            }];
        }];
    }
}

// Nothing while the preview is on its way, then its title after an `=`, once.
uint64_t legal_preview_title(uint8_t *out, size_t room) {
    @autoreleasepool {
        NSString *title = answer;
        if (!title) return 0;
        answer = nil;
        return put(title, out, room) ?: put(@"=", out, room);
    }
}

void legal_preview_stop(void) {
    [asking cancel];
    asking = nil;
    answer = nil;
}
