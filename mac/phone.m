// Shares a client's files with another device on the same Wi-Fi, both ways. While a QR code is on
// screen, a small web server gives the device a page that sends photos and files and lists the ones
// already here. Any browser will do, so there's nothing to install. The address holds a random key
// that's new each time, and nothing is answered without it. Nothing leaves the network.
#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <stdatomic.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import "files.h"

static const long long most_bytes = 300LL << 20;
static const int most_visitors = 12;

@interface PhoneLink : NSObject
@property(nonatomic, copy) NSString *key, *folder, *shared, *title;
@property(nonatomic) uint64_t client, number;
@property(nonatomic, strong) dispatch_source_t door;
@end
@implementation PhoneLink
@end

// Only the main thread touches `link_now`. Other threads compare `number` with `open_number`.
static PhoneLink *link_now;
static atomic_ullong open_number;
static atomic_int visitors, phones, receiving;

static NSString *const page =
    @"<!doctype html><html><head><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1,viewport-fit=cover'>"
     "<title>Legal Studio</title><style>*{box-sizing:border-box}body{margin:0;font:17px -apple-system,system-ui,sans-serif;color:#1f1f1f;background:#fff}"
     "header{background:#a3162e;border-bottom:3px solid #f2b233;color:#fff;padding:22px 20px;font-size:22px;font-weight:600;overflow-wrap:anywhere}"
     "main{padding:20px;padding-bottom:calc(20px + env(safe-area-inset-bottom))}label{display:block;background:#a3162e;color:#fff;text-align:center;"
     "font-weight:600;padding:17px;border-radius:12px;margin-bottom:12px}label.two{background:#fff;color:#1f1f1f;border:1px solid #d3d3da}"
     "input{position:absolute;opacity:0;width:1px;height:1px}input:focus-visible+span{text-decoration:underline}"
     "li{display:flex;gap:12px;padding:13px 0;border-bottom:1px solid #e4e4e9}ul{list-style:none;margin:12px 0 0;padding:0}"
     "li span{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}b{font-weight:600;color:#66666b}.ok{color:#1b7048}.no{color:#c0341d}"
     "h2{font-size:17px;margin:30px 0 0}a{flex:1;color:#24439b;text-decoration:none;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}"
     "main{max-width:640px;margin:auto}body.over{outline:4px solid #f2b233;outline-offset:-4px}</style></head>"
     "<body><header>%@</header><main><label><input type=file multiple accept='image/*'><span>Send photos</span></label>"
     "<label class=two><input type=file multiple accept='.pdf,.doc,.docx,.rtf,.odt,.txt,.xls,.xlsx,application/pdf,image/*'><span>Send files</span></label><ul id=sent></ul><h2 hidden>Files</h2><ul id=here></ul></main>"
     "<script>const list=document.querySelector('#sent'),here=document.querySelector('#here'),wait=[];let busy=false,was='';"
     "function next(){if(busy||!wait.length)return;busy=true;const[file,mark]=wait.shift(),x=new XMLHttpRequest();"
     "x.open('POST',location.pathname+'/file?name='+encodeURIComponent(file.name));"
     "x.upload.onprogress=e=>{if(e.lengthComputable)mark.textContent=Math.floor(99*e.loaded/e.total)+'%%'};"
     "const end=ok=>{mark.textContent=ok?'Sent':'Not sent';mark.className=ok?'ok':'no';busy=false;next();look()};"
     "x.onload=()=>end(x.status===200);x.onerror=x.onabort=()=>end(false);x.send(file)}"
     "function add(files){for(const file of files){"
     "const row=document.createElement('li'),name=document.createElement('span'),mark=document.createElement('b');"
     "name.textContent=file.name;mark.textContent='Waiting';row.append(name,mark);list.prepend(row);wait.push([file,mark])}next()}"
     "for(const input of document.querySelectorAll('input'))input.onchange=()=>{add([...input.files]);input.value=''};"
     "const over=on=>e=>{e.preventDefault();document.body.classList.toggle('over',on)};"
     "document.ondragover=over(true);document.ondragleave=over(false);document.ondrop=e=>{over(false)(e);add(e.dataTransfer.files)};"
     "async function look(){try{const r=await fetch(location.pathname+'/list');if(!r.ok)return;const text=await r.text();if(text===was)return;was=text;"
     "const names=JSON.parse(text);document.querySelector('h2').hidden=!names.length;here.replaceChildren(...names.map(name=>{"
     "const row=document.createElement('li'),link=document.createElement('a');link.textContent=name;link.target='_blank';link.rel='noopener';"
     "link.href=location.pathname+'/get?name='+encodeURIComponent(name);row.append(link);return row}))}catch{}}"
     "look();setInterval(()=>{if(!document.hidden)look()},3000);"
     "</script></body></html>";

static bool send_all(int fd, const void *bytes, size_t len) {
    const char *at = bytes;
    while (len) {
        ssize_t n = send(fd, at, len, 0);
        if (n <= 0) return false;
        at += n;
        len -= (size_t)n;
    }
    return true;
}

static void answer(int fd, const char *status, NSString *body) {
    NSData *bytes = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSString *head = [NSString stringWithFormat:@"HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\nCache-Control: no-store\r\n"
                                                 "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
                                                 "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'\r\n"
                                                 "Connection: close\r\n\r\n", status, (unsigned long)bytes.length];
    NSData *top = [head dataUsingEncoding:NSUTF8StringEncoding];
    if (send_all(fd, top.bytes, top.length)) send_all(fd, bytes.bytes, bytes.length);
}

// Compares in the same time wherever the first difference is.
static bool same(NSString *a, NSString *b) {
    const char *x = a.UTF8String, *y = b.UTF8String;
    size_t n = strlen(x);
    if (n != strlen(y)) return false;
    unsigned char off = 0;
    for (size_t i = 0; i < n; i++) off |= (unsigned char)(x[i] ^ y[i]);
    return off == 0;
}

static NSString *plain_name(NSString *name) {
    NSMutableCharacterSet *bad = [NSMutableCharacterSet characterSetWithCharactersInString:@"/:\\"];
    [bad formUnionWithCharacterSet:NSCharacterSet.controlCharacterSet];
    [bad formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
    NSString *out = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"-"];
    while ([out hasPrefix:@"."]) out = [out substringFromIndex:1];
    NSString *type = out.pathExtension, *stem = out.stringByDeletingPathExtension;
    if (stem.length > 80) stem = [stem substringToIndex:[stem rangeOfComposedCharacterSequenceAtIndex:80].location];
    return stem.length ? [stem stringByAppendingPathExtension:type] : nil;
}

// Saves what follows the request's head. Returns the HTTP status for how it went.
static const char *take_file(int fd, PhoneLink *link, NSString *name, long long length, NSData *begun) {
    name = plain_name(name);
    if (!name || ![legal_known_types() containsObject:name.pathExtension.lowercaseString]) return "415 Unsupported Media Type";
    if (length <= 0) return "411 Length Required";
    if (length > most_bytes) return "413 Content Too Large";
    NSString *path = [link.folder stringByAppendingPathComponent:[NSString stringWithFormat:@"phone-%@.%@", NSUUID.UUID.UUIDString, name.pathExtension.lowercaseString]];
    FILE *file = fopen(path.fileSystemRepresentation, "wx");
    if (!file) return "500 Internal Server Error";
    atomic_fetch_add(&receiving, 1);
    long long left = length;
    size_t first = (size_t)MIN((long long)begun.length, left);
    bool good = first == 0 || fwrite(begun.bytes, 1, first, file) == first;
    left -= (long long)first;
    char part[65536];
    while (good && left > 0 && atomic_load(&open_number) == link.number) {
        ssize_t n = recv(fd, part, (size_t)MIN((long long)sizeof part, left), 0);
        good = n > 0 && fwrite(part, 1, (size_t)n, file) == (size_t)n;
        left -= MAX(n, 0);
    }
    good = fclose(file) == 0 && good && left == 0;
    atomic_fetch_sub(&receiving, 1);
    if (good) legal_arrived(path, name, link.client);
    else unlink(path.fileSystemRepresentation);
    return good ? "200 OK" : "400 Bad Request";
}

// The client's files, newest first.
static NSArray<NSString *> *names_in(NSString *folder) {
    NSArray *keys = @[ NSURLAddedToDirectoryDateKey, NSURLIsRegularFileKey ];
    NSMutableArray<NSURL *> *all = [NSMutableArray new];
    for (NSURL *one in [NSFileManager.defaultManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:folder] includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles error:nil])
        if ([[one resourceValuesForKeys:keys error:nil][NSURLIsRegularFileKey] boolValue]) [all addObject:one];
    [all sortUsingComparator:^(NSURL *a, NSURL *b) {
        NSDate *x = [a resourceValuesForKeys:keys error:nil][NSURLAddedToDirectoryDateKey], *y = [b resourceValuesForKeys:keys error:nil][NSURLAddedToDirectoryDateKey];
        return [y ?: NSDate.distantPast compare:x ?: NSDate.distantPast];
    }];
    return [all valueForKey:@"lastPathComponent"];
}

// Sends one of the client's files. Only a name that's in the list is looked up.
static void send_file(int fd, PhoneLink *link, NSString *name) {
    NSString *found = nil;
    for (NSString *one in names_in(link.shared)) if ([one.precomposedStringWithCanonicalMapping isEqualToString:name.precomposedStringWithCanonicalMapping]) found = one;
    FILE *file = found ? fopen([link.shared stringByAppendingPathComponent:found].fileSystemRepresentation, "r") : NULL;
    struct stat about;
    if (!file || fstat(fileno(file), &about)) {
        if (file) fclose(file);
        return answer(fd, "404 Not Found", @"");
    }
    NSString *type = [UTType typeWithFilenameExtension:found.pathExtension].preferredMIMEType ?: @"application/octet-stream";
    bool page = [type isEqualToString:@"text/html"];
    NSString *title = [found stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    NSString *head = [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\nContent-Type: %@%s\r\nContent-Length: %lld\r\nContent-Disposition: inline; filename*=UTF-8''%@\r\nCache-Control: no-store\r\n"
                                                 "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n%sConnection: close\r\n\r\n", type, page ? "; charset=utf-8" : "", (long long)about.st_size, title,
                                                 page ? "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; sandbox\r\n" : ""];
    NSData *top = [head dataUsingEncoding:NSUTF8StringEncoding];
    bool good = send_all(fd, top.bytes, top.length);
    char part[65536];
    size_t n;
    while (good && atomic_load(&open_number) == link.number && (n = fread(part, 1, sizeof part, file)) > 0) good = send_all(fd, part, n);
    fclose(file);
}

static void serve(int fd, PhoneLink *link) {
    NSMutableData *head = [NSMutableData new];
    NSData *gap = [NSData dataWithBytes:"\r\n\r\n" length:4];
    NSRange end = { NSNotFound, 0 };
    char part[4096];
    while (end.location == NSNotFound) {
        ssize_t n = recv(fd, part, sizeof part, 0);
        if (n <= 0 || head.length > 16384) return;
        [head appendBytes:part length:(NSUInteger)n];
        end = [head rangeOfData:gap options:0 range:NSMakeRange(0, head.length)];
    }
    NSString *top = [[NSString alloc] initWithData:[head subdataWithRange:NSMakeRange(0, end.location)] encoding:NSUTF8StringEncoding];
    NSArray<NSString *> *lines = [top componentsSeparatedByString:@"\r\n"];
    NSArray<NSString *> *ask = [lines.firstObject componentsSeparatedByString:@" "];
    if (ask.count != 3) return answer(fd, "400 Bad Request", @"");
    NSURLComponents *url = [NSURLComponents componentsWithString:ask[1]];
    NSArray<NSString *> *steps = [url.path componentsSeparatedByString:@"/"];
    if (steps.count < 2 || !same(steps[1], link.key) || atomic_load(&open_number) != link.number) return answer(fd, "404 Not Found", @"");
    if ([ask[0] isEqualToString:@"GET"] && steps.count == 2) {
        atomic_store(&phones, 1);
        NSString *title = link.title.length ? link.title : @"Legal Studio";
        title = [[title stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
        return answer(fd, "200 OK", [NSString stringWithFormat:page, title]);
    }
    NSString *name = nil;
    for (NSURLQueryItem *one in url.queryItems) if ([one.name isEqualToString:@"name"]) name = one.value;
    if ([ask[0] isEqualToString:@"GET"] && steps.count == 3 && [steps[2] isEqualToString:@"list"]) {
        NSData *names = [NSJSONSerialization dataWithJSONObject:names_in(link.shared) ?: @[] options:0 error:nil];
        return answer(fd, "200 OK", [[NSString alloc] initWithData:names encoding:NSUTF8StringEncoding]);
    }
    if ([ask[0] isEqualToString:@"GET"] && steps.count == 3 && [steps[2] isEqualToString:@"get"]) return send_file(fd, link, name ?: @"");
    if (![ask[0] isEqualToString:@"POST"] || steps.count != 3 || ![steps[2] isEqualToString:@"file"]) return answer(fd, "404 Not Found", @"");
    long long length = 0;
    for (NSString *line in lines) if ([line.lowercaseString hasPrefix:@"content-length:"]) length = [line substringFromIndex:15].longLongValue;
    NSUInteger from = NSMaxRange(end);
    answer(fd, take_file(fd, link, name ?: @"", length, [head subdataWithRange:NSMakeRange(from, head.length - from)]), @"");
}

// This Mac's address on its Wi-Fi or wired network.
static NSString *own_address(void) {
    struct ifaddrs *all = NULL;
    if (getifaddrs(&all)) return nil;
    NSString *best = nil;
    int rank = 1000;
    for (struct ifaddrs *one = all; one; one = one->ifa_next) {
        if (!one->ifa_addr || one->ifa_addr->sa_family != AF_INET || strncmp(one->ifa_name, "en", 2)) continue;
        if (!(one->ifa_flags & IFF_UP) || !(one->ifa_flags & IFF_RUNNING)) continue;
        char name[INET_ADDRSTRLEN];
        struct in_addr at = ((struct sockaddr_in *)one->ifa_addr)->sin_addr;
        if ((ntohl(at.s_addr) >> 16) == 0xA9FE || !inet_ntop(AF_INET, &at, name, sizeof name)) continue;
        int n = atoi(one->ifa_name + 2);
        if (n < rank) {
            rank = n;
            best = @(name);
        }
    }
    freeifaddrs(all);
    return best;
}

void legal_phone_stop(void) {
    PhoneLink *old = link_now;
    link_now = nil;
    atomic_store(&open_number, 0);
    if (old.door) dispatch_source_cancel(old.door);
}

// Opens the door for a client's files, which are in `shared`, and writes the address for the other
// device. What it sends lands in `folder`. Returns the address's length, or 0 when this Mac isn't on a
// network.
uint64_t legal_phone_start(const uint8_t *folder, size_t folder_len, const uint8_t *shared, size_t shared_len, const uint8_t *title, size_t title_len, uint64_t client, uint8_t *out, size_t room) {
    @autoreleasepool {
        legal_phone_stop();
        NSString *own = own_address();
        if (!own) return 0;
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) return 0;
        struct sockaddr_in at = { .sin_len = sizeof at, .sin_family = AF_INET };
        inet_pton(AF_INET, own.UTF8String, &at.sin_addr);
        socklen_t size = sizeof at;
        if (bind(fd, (struct sockaddr *)&at, sizeof at) || listen(fd, 16) || getsockname(fd, (struct sockaddr *)&at, &size)) {
            close(fd);
            return 0;
        }
        fcntl(fd, F_SETFL, O_NONBLOCK);
        fcntl(fd, F_SETFD, FD_CLOEXEC);
        PhoneLink *link = [PhoneLink new];
        uint8_t random[16];
        arc4random_buf(random, sizeof random);
        NSMutableString *key = [NSMutableString new];
        for (size_t i = 0; i < sizeof random; i++) [key appendFormat:@"%02x", random[i]];
        link.key = key;
        link.folder = [[NSString alloc] initWithBytes:folder length:folder_len encoding:NSUTF8StringEncoding];
        link.shared = [[NSString alloc] initWithBytes:shared length:shared_len encoding:NSUTF8StringEncoding];
        link.title = [[NSString alloc] initWithBytes:title length:title_len encoding:NSUTF8StringEncoding];
        link.client = client;
        static uint64_t count;
        link.number = ++count;
        atomic_store(&open_number, link.number);
        atomic_store(&phones, 0);
        dispatch_queue_t rooms = dispatch_queue_create("phone.visit", DISPATCH_QUEUE_CONCURRENT);
        link.door = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_queue_create("phone.door", NULL));
        __weak PhoneLink *mine = link;
        dispatch_source_set_event_handler(link.door, ^{
            int in = accept(fd, NULL, NULL);
            if (in < 0) return;
            PhoneLink *here = mine;
            if (!here || atomic_load(&visitors) >= most_visitors) {
                close(in);
                return;
            }
            int yes = 1;
            struct timeval patience = { .tv_sec = 20 };
            fcntl(in, F_SETFL, 0);
            fcntl(in, F_SETFD, FD_CLOEXEC);
            setsockopt(in, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
            setsockopt(in, SOL_SOCKET, SO_RCVTIMEO, &patience, sizeof patience);
            setsockopt(in, SOL_SOCKET, SO_SNDTIMEO, &patience, sizeof patience);
            atomic_fetch_add(&visitors, 1);
            dispatch_async(rooms, ^{
                @autoreleasepool { serve(in, here); }
                close(in);
                atomic_fetch_sub(&visitors, 1);
            });
        });
        dispatch_source_set_cancel_handler(link.door, ^{ close(fd); });
        link_now = link;
        dispatch_resume(link.door);
        NSData *url = [[NSString stringWithFormat:@"http://%@:%d/%@", own, ntohs(at.sin_port), key] dataUsingEncoding:NSUTF8StringEncoding];
        if (url.length > room) return 0;
        memcpy(out, url.bytes, url.length);
        return url.length;
    }
}

// 0 while nobody has opened the page, 1 once a phone has, 2 while a file is coming in.
uint64_t legal_phone_state(void) { return atomic_load(&receiving) ? 2 : atomic_load(&phones) ? 1 : 0; }
