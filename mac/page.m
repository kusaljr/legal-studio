// The judgment shown in the window: a web view laid over the space the app keeps free for it. The
// same space holds a draft, which can be edited, or a preview of any other file.
// Also reads the CAPTCHA's pixels and the icons. Everything here runs on the main thread.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <Quartz/Quartz.h>
#import <WebKit/WebKit.h>
#import "page.h"

// From the `ui` package: the window behind a host handle.
extern void *blood_mac_nswindow(uint64_t host);

static bool shared_command(NSString *name);

@interface LegalPage : NSObject <WKNavigationDelegate>
@property(nonatomic, strong) WKWebView *view;
@property(nonatomic, copy) NSString *path;
// True for a converted Word page. Other files fit themselves to the view.
@property(nonatomic) bool isWord;
// True for a draft. What's typed in it is written back to its file.
@property(nonatomic) bool isDraft;
@property(nonatomic) bool isReady;
@property(nonatomic, copy) NSString *saved;
@property(nonatomic, strong) NSTimer *clock;
- (void)save:(void (^)(void))then;
@end

@implementation PaperView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags held = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    bool shift = held & NSEventModifierFlagShift;
    NSResponder *first = self.window.firstResponder;
    bool mine = [first isKindOfClass:NSView.class] && [(NSView *)first isDescendantOf:self];
    if (mine && (held & ~NSEventModifierFlagShift) == NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        NSDictionary *actions = @{ @"c" : @"copy:", @"x" : @"cut:", @"v" : @"pasteAsPlainText:", @"a" : @"selectAll:" };
        if (!shift && actions[key] && [NSApp sendAction:NSSelectorFromString(actions[key]) to:nil from:self]) return YES;
        NSDictionary *commands = @{ @"b" : @"bold", @"i" : @"italic", @"u" : @"underline", @"z" : shift ? @"redo" : @"undo" };
        if (shared_command(commands[key])) return YES;
    }
    return [super performKeyEquivalent:event];
}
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
    if (!self.isWord && !self.isDraft) return;
    CGFloat width = self.view.bounds.size.width;
    // A draft is a sheet of A4, 794 points wide, with a little of the desk on both sides.
    CGFloat zoom = self.isDraft ? MIN(MAX(width / 842, 0.5), 1.0) : MIN(MAX(width / 760, 1.0), 1.35);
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

// The draft as a whole page, without what makes it editable.
static NSString *const whole =
    @"(()=>{const page=document.documentElement.cloneNode(true),body=page.querySelector('body');"
     "body.removeAttribute('contenteditable');body.removeAttribute('spellcheck');return '<!doctype html>'+page.outerHTML})()";

// Writes the draft to its file if it changed. The view outlives being closed until that's done.
- (void)save:(void (^)(void))then {
    if (!self.isDraft || !self.isReady) {
        if (then) then();
        return;
    }
    NSString *path = self.path;
    [self.view evaluateJavaScript:whole completionHandler:^(id page, NSError *error) {
        if ([page isKindOfClass:NSString.class] && ![page isEqualToString:self.saved]
            && [NSFileManager.defaultManager fileExistsAtPath:path]
            && [page writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]
            && [path isEqualToString:self.path]) self.saved = page;
        if (then) then();
    }];
}

// Makes the page editable. A click on a gap selects all of it, and one that's been filled in loses
// its color.
static NSString *const edit =
    @"(()=>{const body=document.body,open=m=>/^\\[[^]*\\]$/.test(m.textContent);"
     "body.contentEditable='true';body.spellcheck=false;document.execCommand('styleWithCSS',false,true);"
     "body.addEventListener('click',e=>{const m=e.target.closest&&e.target.closest('mark');"
     "if(m&&open(m)&&getSelection().isCollapsed)getSelection().selectAllChildren(m)});"
     "body.addEventListener('input',()=>{for(const m of body.querySelectorAll('mark'))m.classList.toggle('filled',!open(m))})})();0";

- (void)startEditing {
    [self.view evaluateJavaScript:whole completionHandler:^(id page, NSError *error) {
        if (![page isKindOfClass:NSString.class]) return;
        self.saved = page;
        [self fit];
        [self.view evaluateJavaScript:edit completionHandler:^(id done, NSError *problem) {
            self.isReady = true;
            self.view.hidden = NO;
            [self.clock invalidate];
            __weak LegalPage *page = self;
            self.clock = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { [page save:nil]; }];
        }];
    }];
}

- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    if (self.isDraft) {
        [self startEditing];
        return;
    }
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
    self.isReady = false;
    [view reload];
}

- (void)load:(NSString *)path {
    self.path = path;
    self.isWord = false;
    self.isReady = false;
    self.saved = nil;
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
static QLPreviewView *preview;
static NSString *previewed;
// Drafts still being written to disk.
static int saving;

static WKWebView *make_view(NSRect frame) {
    WKWebViewConfiguration *setup = [WKWebViewConfiguration new];
    setup.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    setup.defaultWebpagePreferences.allowsContentJavaScript = NO;
    WKWebView *view = [[PaperView alloc] initWithFrame:frame configuration:setup];
    view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    view.allowsMagnification = YES;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
}

static NSString *text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

// The app's own view is the only other one that takes text.
void legal_refocus(NSWindow *window, NSView *gone) {
    NSResponder *first = window.firstResponder;
    if (![first isKindOfClass:NSView.class] || ![(NSView *)first isDescendantOf:gone]) return;
    for (NSView *view in window.contentView.subviews) {
        if ([view conformsToProtocol:@protocol(NSTextInputClient)]) [window makeFirstResponder:view];
    }
}

// Puts `view` right over the app's own, and so under the layer the app draws its chat and menus on.
static void lay_over(NSView *root, NSView *view) {
    NSView *own = nil;
    for (NSView *one in root.subviews) if ([one conformsToProtocol:@protocol(NSTextInputClient)] && ![one isKindOfClass:WKWebView.class]) own = one;
    [root addSubview:view positioned:NSWindowAbove relativeTo:own];
}

static void close_page(void) {
    if (!shared) return;
    LegalPage *old = shared;
    shared = nil;
    [old.clock invalidate];
    if (old.isDraft) {
        saving++;
        [old save:^{ saving--; }];
    }
    legal_refocus(old.view.window, old.view);
    [old.view removeFromSuperview];
}

static void close_preview(void) {
    if (!preview) return;
    legal_refocus(preview.window, preview);
    [preview removeFromSuperview];
    [preview close];
    preview = nil;
    previewed = nil;
}

static void place_page(NSView *root, NSRect frame, NSString *path, bool draft) {
    if (shared && ![shared.path isEqualToString:path]) close_page();
    if (!shared) {
        shared = [LegalPage new];
        shared.isDraft = draft;
        shared.view = make_view(frame);
        shared.view.navigationDelegate = shared;
    }
    if (shared.view.superview != root) lay_over(root, shared.view);
    if (!NSEqualRects(shared.view.frame, frame)) {
        shared.view.frame = frame;
        [shared fit];
    }
    if (!shared.path) [shared load:path];
}

static void place_preview(NSView *root, NSRect frame, NSString *path) {
    if (!preview) {
        preview = [[QLPreviewView alloc] initWithFrame:frame style:QLPreviewViewStyleNormal];
        preview.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        preview.shouldCloseWithWindow = NO;
    }
    if (preview.superview != root) lay_over(root, preview);
    if (!NSEqualRects(preview.frame, frame)) preview.frame = frame;
    if (![previewed isEqualToString:path]) {
        previewed = path;
        preview.previewItem = [NSURL fileURLWithPath:path];
    }
}

// Lays the file at `path` over the window. `kind` is 0 for a judgment, 1 for a draft and 2 for any other file.
void legal_page_show(uint64_t host, const uint8_t *path, size_t path_len, uint64_t kind, double x, double y, double w, double h) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        if (!window) return;
        NSView *root = window.contentView;
        // The app counts from the top of the window, AppKit from the bottom.
        NSRect frame = NSMakeRect(x, root.isFlipped ? y : root.bounds.size.height - y - h, w, h);
        if (kind == 2) {
            close_page();
            place_preview(root, frame, text(path, path_len));
        } else {
            close_preview();
            place_page(root, frame, text(path, path_len), kind == 1);
        }
    }
}

void legal_page_hide(void) {
    @autoreleasepool {
        close_page();
        close_preview();
    }
}

// Hides what's laid over the window for as long as the app draws something there itself.
void legal_page_cover(uint64_t on) {
    if (shared && (on || shared.view.hidden)) shared.view.hidden = on || (shared.isDraft && !shared.isReady) || shared.view.isLoading;
    if (preview) preview.hidden = on != 0;
}

// True while an edited draft is on its way to the disk.
bool legal_is_saving(void) { return saving > 0; }

// Waits a moment for what was last typed to reach the disk.
void legal_page_save(void) {
    @autoreleasepool {
        if (shared.isDraft) {
            saving++;
            [shared save:^{ saving--; }];
        }
        NSDate *end = [NSDate dateWithTimeIntervalSinceNow:2];
        while (saving > 0 && end.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}

static bool shared_command(NSString *name) {
    if (!name || !shared.isDraft || !shared.isReady) return false;
    [shared.view evaluateJavaScript:[NSString stringWithFormat:@"document.execCommand('%@');0", name] completionHandler:nil];
    return true;
}

// Does one of the editor's commands, such as bold, to what's selected in the draft.
void legal_page_edit(const uint8_t *name, size_t len) {
    @autoreleasepool {
        NSString *command = text(name, len);
        NSArray *known = @[ @"bold", @"italic", @"underline", @"undo", @"redo", @"justifyLeft", @"justifyCenter", @"justifyRight", @"justifyFull" ];
        if (![known containsObject:command] || !shared_command(command)) return;
        [shared.view.window makeFirstResponder:shared.view];
    }
}

// Paper is A4. A draft draws its own left margin, since a court paper has the drafter's note in it.
static NSPrintInfo *paper(bool draft) {
    NSPrintInfo *info = [NSPrintInfo.sharedPrintInfo copy];
    info.paperSize = NSMakeSize(595.28, 841.89);
    info.topMargin = info.bottomMargin = draft ? 72 : 36;
    info.leftMargin = draft ? 18 : 36;
    info.rightMargin = draft ? 18 : 36;
    info.horizontalPagination = NSPrintingPaginationModeFit;
    info.verticalPagination = NSPrintingPaginationModeAutomatic;
    info.horizontallyCentered = NO;
    info.verticallyCentered = NO;
    return info;
}

static NSPrintOperation *print_job(NSString *path) {
    NSPrintOperation *job = nil;
    if (shared.isDraft && [shared.path isEqualToString:path]) {
        NSPrintInfo *info = paper(true);
        job = [shared.view printOperationWithPrintInfo:info];
        job.view.frame = NSMakeRect(0, 0, info.paperSize.width, info.paperSize.height);
    } else if ([path.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
        PDFDocument *pdf = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
        job = [pdf printOperationForPrintInfo:paper(false) scalingMode:kPDFPrintPageScaleDownToFit autoRotate:YES];
    } else {
        NSImage *image = [[NSImage alloc] initWithContentsOfFile:path];
        NSPrintInfo *info = paper(false);
        if (image.size.width > image.size.height) info.orientation = NSPaperOrientationLandscape;
        NSSize room = NSMakeSize(info.paperSize.width - 72, info.paperSize.height - 72);
        NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, room.width, room.height)];
        view.imageScaling = NSImageScaleProportionallyUpOrDown;
        view.image = image;
        if (image) job = [NSPrintOperation printOperationWithView:view printInfo:info];
    }
    job.jobTitle = path.lastPathComponent.stringByDeletingPathExtension;
    return job;
}

// Opens the print window for the file on screen.
void legal_page_print(uint64_t host, const uint8_t *path, size_t len) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        NSPrintOperation *job = print_job(text(path, len));
        if (window && job) [job runOperationModalForWindow:window delegate:nil didRunSelector:NULL contextInfo:NULL];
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
