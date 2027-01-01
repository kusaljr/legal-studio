#import <WebKit/WebKit.h>

// A web view with the usual editing shortcuts, which otherwise need an Edit menu.
@interface PaperView : WKWebView
@end

// True while an edited draft is on its way to the disk.
bool legal_is_saving(void);

// Gives typing back to the app's own view when `gone` is about to leave the window.
void legal_refocus(NSWindow *window, NSView *gone);
