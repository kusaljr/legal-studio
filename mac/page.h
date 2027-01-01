#import <WebKit/WebKit.h>

// A web view with the usual editing shortcuts, which otherwise need an Edit menu.
@interface PaperView : WKWebView
@end

// Gives typing back to the app's own view when `gone` is about to leave the window.
void legal_refocus(NSWindow *window, NSView *gone);
