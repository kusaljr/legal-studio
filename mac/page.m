// The judgment shown in the window: a web view laid over the space the app keeps free for it.
// Also reads the CAPTCHA's pixels, the text of a PDF and the icons. Everything here runs on the main thread.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <WebKit/WebKit.h>

// From the `ui` package: the window behind a host handle.
extern void *blood_mac_nswindow(uint64_t host);

@interface LegalPage : NSObject <WKNavigationDelegate>
@property(nonatomic, strong) WKWebView *view;
@property(nonatomic, copy) NSString *path;
// True for a converted Word page. Other files fit themselves to the view.
@property(nonatomic) bool isWord;
@end

// Lets a converted Word page use the whole view. Its lines otherwise break where a narrow page with
// fonts macOS lacks would break them. Margins shrink a little, and each table cell keeps its share of
// the text's width. Lines ending in a run of dots aren't justified, since the dots wrap as one
// long word and the line above would be stretched thin. Returns whether this is such a page.
static NSString *const widen =
    @"(()=>{if(!document.querySelector('meta[name=viewport]'))return false;"
     "const size=v=>parseFloat(v)||0;"
     "document.body.style.cssText='max-width:900px;margin:0 auto';"
     "for(const p of document.querySelectorAll('p'))if(/\\.{12}/.test(p.textContent))p.style.textAlign='left';"
     "for(const page of document.querySelectorAll('body>div')){"
     "const was=getComputedStyle(page),text=size(was.width);if(!text)continue;"
     "const left=Math.min(size(was.paddingLeft),56),right=Math.min(size(was.paddingRight),56);"
     "for(const table of page.querySelectorAll('table')){let widest=0;"
     "for(const row of table.rows){let sum=0;for(const cell of row.cells){"
     "const box=cell.firstElementChild,w=box?size(box.style.maxWidth):0;if(!w)continue;"
     "sum+=w;cell.style.width=100*w/text+'%';box.style.maxWidth='none'}widest=Math.max(widest,sum)}"
     "if(widest)table.style.width=Math.min(100,100*widest/text)+'%'}"
     "page.style.boxSizing='border-box';page.style.width='100%';"
     "page.style.paddingLeft=left+'px';page.style.paddingRight=right+'px'}return true})()";

@implementation LegalPage

- (void)fit {
    if (!self.isWord) return;
    CGFloat zoom = MIN(MAX(self.view.bounds.size.width / 760, 1.0), 1.35);
    if (fabs(zoom - self.view.pageZoom) > 0.001) self.view.pageZoom = zoom;
}

// A judgment is only ever read, so nothing in it may lead anywhere else.
- (void)webView:(WKWebView *)view
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    bool ours = action.navigationType == WKNavigationTypeOther
        && (action.request.URL.isFileURL || [action.request.URL.scheme isEqualToString:@"about"]);
    decide(ours ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    if (![self.path.stringByDeletingLastPathComponent.pathExtension isEqualToString:@"qlpreview"]) {
        view.hidden = NO;
        return;
    }
    [view evaluateJavaScript:widen completionHandler:^(id word, NSError *error) {
        self.isWord = [word isKindOfClass:NSNumber.class] && [word boolValue];
        [self fit];
        view.hidden = NO;
    }];
}

- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    view.hidden = NO;
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)view {
    [view reload];
}

- (void)load:(NSString *)path {
    self.path = path;
    self.isWord = false;
    self.view.pageZoom = 1;
    self.view.hidden = YES;
    NSURL *file = [NSURL fileURLWithPath:path];
    NSURL *folder = file.URLByDeletingLastPathComponent;
    if ([@[ @"jpg", @"jpeg", @"png", @"gif", @"tif", @"tiff" ] containsObject:path.pathExtension]) {
        // On its own a scan would open at full size, far wider than the window.
        NSString *page = [path stringByAppendingString:@".html"];
        NSString *html = [NSString stringWithFormat:@"<!doctype html><style>body{margin:0}img{width:100%%}</style><img src=\"%@\">", file.lastPathComponent];
        [html writeToFile:page atomically:YES encoding:NSUTF8StringEncoding error:nil];
        file = [NSURL fileURLWithPath:page];
    }
    [self.view loadFileURL:file allowingReadAccessToURL:folder];
}

@end

static LegalPage *shared;

static WKWebView *make_view(NSRect frame) {
    WKWebViewConfiguration *setup = [WKWebViewConfiguration new];
    setup.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    setup.defaultWebpagePreferences.allowsContentJavaScript = NO;
    WKWebView *view = [[WKWebView alloc] initWithFrame:frame configuration:setup];
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    view.allowsMagnification = YES;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
}

static NSString *text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

static void place(NSView *root, NSString *path, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    // The app counts from the top of the window, AppKit from the bottom.
    NSRect frame = NSMakeRect(x, root.isFlipped ? y : root.bounds.size.height - y - h, w, h);
    if (!shared) {
        shared = [LegalPage new];
        shared.view = make_view(frame);
        shared.view.navigationDelegate = shared;
    }
    if (shared.view.superview != root) [root addSubview:shared.view];
    if (!NSEqualRects(shared.view.frame, frame)) {
        shared.view.frame = frame;
        [shared fit];
    }
    if (![shared.path isEqualToString:path]) [shared load:path];
}

void legal_page_show(uint64_t host, const uint8_t *path, size_t path_len, double x, double y, double w, double h) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        if (window) place(window.contentView, text(path, path_len), x, y, w, h);
    }
}

void legal_page_hide(void) {
    @autoreleasepool {
        if (!shared) return;
        NSWindow *window = shared.view.window;
        NSResponder *first = window.firstResponder;
        [shared.view removeFromSuperview];
        bool focused = [first isKindOfClass:NSView.class] && [(NSView *)first isDescendantOf:shared.view];
        if (focused) {
            // Typing goes back to the app's own view, the only other one that takes text.
            for (NSView *view in window.contentView.subviews) {
                if ([view conformsToProtocol:@protocol(NSTextInputClient)]) [window makeFirstResponder:view];
            }
        }
        shared = nil;
    }
}

// Decodes the image at `path` to RGBA. Returns its size as `width << 32 | height`, or 0.
uint64_t legal_image_pixels(const uint8_t *path, size_t path_len, uint8_t *out, size_t room) {
    @autoreleasepool {
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:text(path, path_len)], NULL);
        if (!source) return 0;
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
        CFRelease(source);
        if (!image) return 0;
        size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
        uint64_t size = 0;
        if (w > 0 && h > 0 && w <= 4096 && h <= 4096 && w * h * 4 <= room) {
            CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef context = CGBitmapContextCreate(out, w, h, 8, w * 4, space, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
            CGColorSpaceRelease(space);
            if (context) {
                CGContextDrawImage(context, CGRectMake(0, 0, w, h), image);
                CGContextRelease(context);
                for (size_t i = 3; i < w * h * 4; i += 4) out[i] = 255;
                size = ((uint64_t)w << 32) | h;
            }
        }
        CGImageRelease(image);
        return size;
    }
}

// Writes as much of the PDF's text as fits in `out`, as UTF-8. Returns its length.
uint64_t legal_pdf_text(const uint8_t *path, size_t path_len, uint8_t *out, size_t room) {
    @autoreleasepool {
        NSString *all = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:text(path, path_len)]].string;
        NSData *bytes = [all dataUsingEncoding:NSUTF8StringEncoding];
        size_t n = MIN(bytes.length, room);
        if (n) memcpy(out, bytes.bytes, n);
        return n;
    }
}

static const uint8_t app_png[] = {
#embed "icons/app.png"
};
static const uint8_t codex_png[] = {
#embed "icons/codex.png"
};
static const uint8_t antigravity_png[] = {
#embed "icons/antigravity.png"
};

static NSImage *embedded(const uint8_t *bytes, size_t len) {
    return [[NSImage alloc] initWithData:[NSData dataWithBytesNoCopy:(void *)bytes length:len freeWhenDone:NO]];
}

// Claude's logo isn't ours to hand out, so it's read from the copy Anthropic put on this Mac with
// Claude Code's extension for VS Code and the editors made from it. Nil if there isn't one.
static NSImage *claude_icon(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *editor in @[ @".vscode", @".vscode-insiders", @".cursor", @".windsurf", @".antigravity" ]) {
        NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:[editor stringByAppendingPathComponent:@"extensions"]];
        for (NSString *name in [files contentsOfDirectoryAtPath:folder error:nil]) {
            if (![name hasPrefix:@"anthropic.claude-code-"]) continue;
            NSString *logo = [folder stringByAppendingPathComponent:[name stringByAppendingPathComponent:@"resources/claude-logo.svg"]];
            NSImage *image = [[NSImage alloc] initWithContentsOfFile:logo];
            if (image.valid) return image;
        }
    }
    return nil;
}

// Draws an agent's icon (0 Claude Code, 1 Codex, 2 Antigravity) as `side` by `side` RGBA pixels.
// Returns 0 if there's no icon for it.
uint64_t legal_icon_pixels(uint64_t which, uint64_t side, uint8_t *out, size_t room) {
    @autoreleasepool {
        if (side == 0 || side > 1024 || side * side * 4 > room) return 0;
        NSImage *image = which == 0 ? claude_icon()
            : which == 1            ? embedded(codex_png, sizeof codex_png)
                                    : embedded(antigravity_png, sizeof antigravity_png);
        if (!image) return 0;
        memset(out, 0, side * side * 4);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(out, side, side, 8, side * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if (!context) return 0;
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
        [image drawInRect:NSMakeRect(0, 0, side, side)];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(context);
        // The window wants colors that aren't multiplied by their alpha yet.
        for (size_t i = 0; i < side * side * 4; i += 4) {
            uint32_t alpha = out[i + 3];
            if (alpha == 0 || alpha == 255) continue;
            for (size_t k = i; k < i + 3; k++) out[k] = MIN((out[k] * 255 + alpha / 2) / alpha, 255);
        }
        return 1;
    }
}

// A bare binary has no icon of its own in the Dock.
void legal_dock_icon(void) {
    @autoreleasepool {
        NSApplication.sharedApplication.applicationIconImage = embedded(app_png, sizeof app_png);
    }
}
