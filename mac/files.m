// A client's files on this Mac: choosing them, taking them from a phone or AirDrop, reading the
// text in them, and their pictures. What arrives waits in one queue for the app to collect.
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#import <stdatomic.h>
#import <sys/xattr.h>
#import "files.h"
#import "page.h"

extern void *blood_mac_nswindow(uint64_t host);

static NSMutableArray<NSDictionary *> *arrived;
static int choosing;
// Files on their way to `arrived`.
static atomic_int coming;

static NSString *text(const uint8_t *bytes, size_t len) {
    return [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding] ?: @"";
}

static size_t give(NSString *s, uint8_t *out, size_t room) {
    NSData *bytes = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (bytes.length > room) return 0;
    memcpy(out, bytes.bytes, bytes.length);
    return bytes.length;
}

NSSet<NSString *> *legal_known_types(void) {
    static NSSet *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = [NSSet setWithArray:@[ @"jpg", @"jpeg", @"png", @"heic", @"heif", @"gif", @"tif", @"tiff", @"webp",
                                       @"pdf", @"doc", @"docx", @"rtf", @"odt", @"txt", @"xls", @"xlsx" ]];
    });
    return types;
}

void legal_arrived(NSString *path, NSString *name, uint64_t client) {
    atomic_fetch_add(&coming, 1);
    dispatch_async(dispatch_get_main_queue(), ^{
        atomic_fetch_sub(&coming, 1);
        if (!arrived) arrived = [NSMutableArray new];
        [arrived addObject:@{ @"path" : path, @"name" : name, @"client" : @(client) }];
    });
}

// Asks which files to add to a client.
void legal_choose_files(uint64_t host, uint64_t client) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        if (!window || choosing) return;
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.allowsMultipleSelection = YES;
        panel.canChooseDirectories = NO;
        NSMutableArray *types = [NSMutableArray new];
        for (NSString *one in legal_known_types()) {
            UTType *type = [UTType typeWithFilenameExtension:one];
            if (type) [types addObject:type];
        }
        panel.allowedContentTypes = types;
        choosing = 1;
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse answer) {
            if (answer == NSModalResponseOK) for (NSURL *url in panel.URLs) legal_arrived(url.path, url.lastPathComponent, client);
            choosing = 0;
        }];
    }
}

// MARK: AirDrop

static NSDate *watching_since;
static uint64_t watching_for;
static NSMutableDictionary<NSString *, NSNumber *> *airdrop_sizes;
static bool airdrop_busy;
static NSTimeInterval airdrop_last;

// macOS marks a file AirDrop saved with the name of the service that received it.
static bool is_airdropped(NSString *path) {
    char mark[512];
    ssize_t n = getxattr(path.fileSystemRepresentation, "com.apple.quarantine", mark, sizeof mark - 1, 0, 0);
    if (n <= 0) return false;
    mark[n] = 0;
    return strstr(mark, "sharingd") != NULL;
}

void legal_airdrop_watch(uint64_t on, uint64_t client) {
    watching_since = on ? [NSDate date] : nil;
    watching_for = client;
    airdrop_sizes = on ? [NSMutableDictionary new] : nil;
}

// Takes what AirDrop has put in Downloads since the watch began. A file counts once its size has
// stayed the same between two looks.
static void look_for_airdrops(void) {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!watching_since || airdrop_busy || now - airdrop_last < 1) return;
    airdrop_last = now;
    airdrop_busy = true;
    NSDate *since = watching_since;
    uint64_t client = watching_for;
    NSMutableDictionary *sizes = airdrop_sizes;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSURL *folder = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
        NSArray *keys = @[ NSURLAddedToDirectoryDateKey, NSURLFileSizeKey, NSURLIsRegularFileKey ];
        NSMutableArray *found = [NSMutableArray new];
        for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            NSDictionary *about = [url resourceValuesForKeys:keys error:nil];
            NSDate *added = about[NSURLAddedToDirectoryDateKey];
            if (![about[NSURLIsRegularFileKey] boolValue] || !added || [added compare:since] == NSOrderedAscending) continue;
            if (![legal_known_types() containsObject:url.pathExtension.lowercaseString] || !is_airdropped(url.path)) continue;
            [found addObject:@[ url.path, about[NSURLFileSizeKey] ?: @0 ]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            airdrop_busy = false;
            if (sizes != airdrop_sizes) return;
            for (NSArray *one in found) {
                NSNumber *before = sizes[one[0]];
                if ([before isEqual:@-1]) continue;
                if ([before isEqual:one[1]]) {
                    legal_arrived(one[0], [one[0] lastPathComponent], client);
                    sizes[one[0]] = @-1;
                } else {
                    sizes[one[0]] = one[1];
                }
            }
        });
    });
}

// The next file that arrived, as its client, name and path on three lines. Returns its length, or 0.
uint64_t legal_next_file(uint8_t *out, size_t room) {
    @autoreleasepool {
        look_for_airdrops();
        NSDictionary *one = arrived.firstObject;
        if (!one) return 0;
        [arrived removeObjectAtIndex:0];
        return give([NSString stringWithFormat:@"%@\n%@\n%@", one[@"client"], one[@"name"], one[@"path"]], out, room);
    }
}

// True while files may still arrive without a phone's help.
uint64_t legal_is_expecting(void) { return choosing || atomic_load(&coming) > 0 || arrived.count > 0; }

// MARK: Reading

static CGImageRef picture_at(NSString *path, size_t most) CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!source) return NULL;
    NSDictionary *how = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @(most)
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)how);
    CFRelease(source);
    return image;
}

static CGImageRef picture_of_page(PDFPage *page, CGFloat most) CF_RETURNS_RETAINED {
    NSRect box = [page boundsForBox:kPDFDisplayBoxCropBox];
    if (page.rotation % 180) box.size = NSMakeSize(box.size.height, box.size.width);
    CGFloat k = most / MAX(MAX(box.size.width, box.size.height), 1);
    NSImage *image = [page thumbnailOfSize:NSMakeSize(box.size.width * k, box.size.height * k) forBox:kPDFDisplayBoxCropBox];
    CGImageRef drawn = [image CGImageForProposedRect:NULL context:nil hints:nil];
    return drawn ? CGImageRetain(drawn) : NULL;
}

// Apple's own text recognition, which runs on this Mac. Nepali shares its letters with Hindi and Marathi.
static NSString *words_in(CGImageRef image) {
    if (!image) return @"";
    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    NSArray *can = [request supportedRecognitionLanguagesAndReturnError:nil];
    NSMutableArray *languages = [NSMutableArray new];
    for (NSString *one in @[ @"ne-NP", @"hi-IN", @"mr-IN", @"en-US" ]) if ([can containsObject:one]) [languages addObject:one];
    request.recognitionLanguages = languages;
    [[[VNImageRequestHandler alloc] initWithCGImage:image options:@{}] performRequests:@[ request ] error:nil];
    NSMutableArray *lines = [NSMutableArray new];
    for (VNRecognizedTextObservation *one in request.results) {
        NSString *line = [one topCandidates:1].firstObject.string;
        if (line) [lines addObject:line];
    }
    return [lines componentsJoinedByString:@"\n"];
}

// Keeps a smaller copy of an image, for an agent to look at.
static void keep_picture(CGImageRef image, NSString *at) {
    if (!image || !at.length) return;
    [NSFileManager.defaultManager createDirectoryAtPath:at.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    CGImageDestinationRef to = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:at], (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
    if (!to) return;
    CGImageDestinationAddImage(to, image, (__bridge CFDictionaryRef)@{ (id)kCGImageDestinationLossyCompressionQuality : @0.7 });
    CGImageDestinationFinalize(to);
    CFRelease(to);
}

static NSString *typed_in(PDFDocument *pdf) {
    return [pdf.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

static bool is_typed(PDFDocument *pdf) { return typed_in(pdf).length >= 20 * pdf.pageCount; }

// The text in a file that has some of its own, or nil for a picture or a scan, whose smaller copy is
// kept at `picture` instead.
static NSString *typed_words(NSString *path, NSString *picture) {
    NSString *type = path.pathExtension.lowercaseString;
    if ([type isEqualToString:@"pdf"]) {
        PDFDocument *pdf = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
        if (is_typed(pdf)) return typed_in(pdf);
        CGImageRef first = picture_of_page([pdf pageAtIndex:0], 1600);
        keep_picture(first, picture);
        if (first) CGImageRelease(first);
        return nil;
    }
    if ([@[ @"txt", @"html", @"htm" ] containsObject:type]) {
        NSString *all = [NSString stringWithContentsOfFile:path usedEncoding:nil error:nil] ?: [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
        if ([type isEqualToString:@"txt"]) return all;
        for (NSString *cut in @[ @"(?is)<(style|script|head)\\b.*?</\\1>", @"(?s)<[^>]+>" ])
            all = [all stringByReplacingOccurrencesOfString:cut withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, all.length)];
        return all;
    }
    if ([@[ @"doc", @"docx", @"rtf", @"odt" ] containsObject:type])
        return [[NSAttributedString alloc] initWithURL:[NSURL fileURLWithPath:path] options:@{} documentAttributes:nil error:nil].string ?: @"";
    CGImageRef image = picture_at(path, 1600);
    if (!image) return @"";
    keep_picture(image, picture);
    CGImageRelease(image);
    return nil;
}

// The text seen in a picture, or in the pages of a scan.
static NSString *seen_words(NSString *path) {
    if (![path.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
        CGImageRef image = picture_at(path, 3000);
        NSString *words = words_in(image);
        if (image) CGImageRelease(image);
        return words;
    }
    PDFDocument *pdf = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
    NSMutableArray *pages = [NSMutableArray new];
    for (NSUInteger i = 0; i < MIN(pdf.pageCount, 60); i++) {
        @autoreleasepool {
            CGImageRef image = picture_of_page([pdf pageAtIndex:i], 2200);
            [pages addObject:words_in(image)];
            if (image) CGImageRelease(image);
        }
    }
    NSString *seen = [pages componentsJoinedByString:@"\n\n"], *typed = typed_in(pdf);
    return seen.length > typed.length ? seen : typed;
}

static void keep_words(NSString *words, NSString *from, NSString *to, NSMutableSet *reading) {
    [NSFileManager.defaultManager createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    // Nothing is kept about a file that was deleted or renamed while it was read.
    if ([NSFileManager.defaultManager fileExistsAtPath:from]) [words writeToFile:to atomically:YES encoding:NSUTF8StringEncoding error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [reading removeObject:to]; });
}

static NSDate *changed(NSString *path) { return [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate; }

// Reads the text in the file at `path` into the one at `into`, which is left empty if there's none.
// A picture or a scan also gets a smaller copy at `picture`, for an agent to look at. Returns 0 while that's
// still going on, 1 when it's done and 2 when there's no such file.
uint64_t legal_read_file(const uint8_t *path, size_t path_len, const uint8_t *into, size_t into_len, const uint8_t *picture, size_t picture_len) {
    @autoreleasepool {
        static NSMutableSet *reading;
        // Seeing text takes long, above all the first time on a Mac, so it has a line of its own.
        static dispatch_queue_t typed, seen;
        if (!reading) {
            reading = [NSMutableSet new];
            dispatch_queue_attr_t line = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
            typed = dispatch_queue_create("files.typed", line);
            seen = dispatch_queue_create("files.seen", line);
        }
        NSString *from = text(path, path_len), *to = text(into, into_len), *copy = text(picture, picture_len);
        NSDate *was = changed(from), *is = changed(to);
        if (!was) return 2;
        if ([reading containsObject:to]) return 0;
        if (is && ([is compare:was] != NSOrderedAscending || was.timeIntervalSinceNow > 0)) return 1;
        [reading addObject:to];
        dispatch_async(typed, ^{
            @autoreleasepool {
                NSString *words = typed_words(from, copy);
                if (words) keep_words(words, from, to, reading);
                else dispatch_async(seen, ^{ @autoreleasepool { keep_words(seen_words(from), from, to, reading); } });
            }
        });
        return 0;
    }
}

// MARK: Pictures

@interface Sketch : NSObject
@property(nonatomic, strong) NSDate *of;
@property(nonatomic, strong) NSDate *since;
@property(nonatomic) bool done;
@property(nonatomic, strong) id image;
@end
@implementation Sketch
@end

// The first page of a document as Quick Look draws it for Finder, which takes a moment and happens
// outside the app. Returns 2 until it's there, then 1 once, or 0 if the file has none.
static int sketch_of(NSString *path, CGFloat side, CGImageRef *image) {
    static NSMutableDictionary<NSString *, Sketch *> *sketches;
    if (!sketches) sketches = [NSMutableDictionary new];
    NSDate *now = changed(path);
    if (!now) return 0;
    // A draft that was just closed may still be on its way to the disk.
    if (legal_is_saving()) return 2;
    Sketch *known = sketches[path];
    if (known && [known.of isEqualToDate:now]) {
        bool late = !known.done && known.since.timeIntervalSinceNow < -20;
        if (!known.done && !late) return 2;
        [sketches removeObjectForKey:path];
        if (!known.image) return 0;
        *image = CGImageRetain((__bridge CGImageRef)known.image);
        return 1;
    }
    Sketch *sketch = sketches[path] = [Sketch new];
    sketch.of = now;
    sketch.since = [NSDate date];
    QLThumbnailGenerationRequest *request = [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:[NSURL fileURLWithPath:path]
        size:CGSizeMake(side, side) scale:1 representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
    [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:request completionHandler:^(QLThumbnailRepresentation *found, NSError *error) {
        id drawn = (__bridge id)found.CGImage;
        dispatch_async(dispatch_get_main_queue(), ^{
            sketch.image = drawn;
            sketch.done = true;
        });
    }];
    return 2;
}

// Draws the file at `path` on a `w` by `h` tile, as RGBA. A photo is cut to the tile's shape if `fill` is 1. Returns 1 when it's drawn, 2 while its
// picture is still being made and 0 if there is none for it.
uint64_t legal_thumbnail(const uint8_t *path, size_t path_len, uint64_t w, uint64_t h, uint64_t fill, uint8_t *out, size_t room) {
    @autoreleasepool {
        if (!w || !h || w > 2048 || h > 2048 || w * h * 4 > room) return 0;
        NSString *from = text(path, path_len);
        NSString *type = from.pathExtension.lowercaseString;
        CGImageRef image = NULL;
        bool photo = [[UTType typeWithFilenameExtension:type] conformsToType:UTTypeImage];
        if ([type isEqualToString:@"pdf"]) {
            // A page can't be drawn once its document is gone.
            NS_VALID_UNTIL_END_OF_SCOPE PDFDocument *pdf = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:from]];
            PDFPage *first = [pdf pageAtIndex:0];
            if (first) image = picture_of_page(first, MAX(w, h) * 1.5);
        } else if (photo) {
            image = picture_at(from, MAX(w, h) * 2);
        } else {
            int state = sketch_of(from, MAX(w, h) * 1.6, &image);
            if (state != 1) return state;
        }
        if (!image) return 0;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(out, w, h, 8, w * 4, space, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if (context) {
            // A photo is shown whole, on the gray of the tile. A page fills its tile from the top.
            CGFloat back = photo ? 0.957 : 1;
            CGContextSetRGBFillColor(context, back, back, photo ? 0.969 : 1, 1);
            CGContextFillRect(context, CGRectMake(0, 0, w, h));
            CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
            CGFloat iw = CGImageGetWidth(image), ih = CGImageGetHeight(image), k = photo && !fill ? MIN(w / iw, h / ih) : MAX(w / iw, h / ih);
            CGContextDrawImage(context, CGRectMake((w - iw * k) / 2, !photo || (fill && ih > iw) ? h - ih * k : (h - ih * k) / 2, iw * k, ih * k), image);
            CGContextRelease(context);
            for (size_t i = 3; i < w * h * 4; i += 4) out[i] = 255;
        }
        CGImageRelease(image);
        return context != NULL;
    }
}

// Draws a QR code `side` pixels wide, as RGBA.
uint64_t legal_qr(const uint8_t *what, size_t len, uint64_t side, uint8_t *out, size_t room) {
    @autoreleasepool {
        if (!side || side > 2048 || side * side * 4 > room) return 0;
        CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [filter setValue:[NSData dataWithBytes:what length:len] forKey:@"inputMessage"];
        [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
        CIImage *code = filter.outputImage;
        if (!code) return 0;
        static CIContext *painter;
        if (!painter) painter = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @YES}];
        CGImageRef image = [painter createCGImage:code fromRect:code.extent];
        if (!image) return 0;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(out, side, side, 8, side * 4, space, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if (context) {
            CGContextSetInterpolationQuality(context, kCGInterpolationNone);
            CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
            CGContextRelease(context);
            for (size_t i = 3; i < side * side * 4; i += 4) out[i] = 255;
        }
        CGImageRelease(image);
        return context != NULL;
    }
}

// MARK: Finder

// Moves a file or folder to the Trash, where it can still be put back.
uint64_t legal_trash(const uint8_t *path, size_t len) {
    @autoreleasepool {
        return [NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:text(path, len)] resultingItemURL:nil error:nil];
    }
}

void legal_reveal(const uint8_t *path, size_t len) {
    @autoreleasepool { [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:text(path, len)] ]]; }
}

void legal_open(const uint8_t *path, size_t len) {
    @autoreleasepool { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:text(path, len)]]; }
}

// Opens the Mac's share menu for a link, where the pointer is.
void legal_share(uint64_t host, const uint8_t *link, size_t len) {
    @autoreleasepool {
        NSView *view = ((__bridge NSWindow *)blood_mac_nswindow(host)).contentView;
        NSURL *url = [NSURL URLWithString:text(link, len)];
        if (!view || !url) return;
        NSPoint at = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
        // The button may have been pressed from the keyboard.
        if (!NSPointInRect(at, view.bounds)) at = NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds));
        static NSSharingServicePicker *menu;
        menu = [[NSSharingServicePicker alloc] initWithItems:@[ url ]];
        [menu showRelativeToRect:NSMakeRect(at.x, at.y, 1, 1) ofView:view preferredEdge:NSRectEdgeMaxY];
    }
}

// Today's date, as 2027-01-31.
uint64_t legal_today(uint8_t *out, size_t room) {
    @autoreleasepool {
        NSDateFormatter *f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"yyyy-MM-dd";
        return give([f stringFromDate:NSDate.date], out, room);
    }
}
