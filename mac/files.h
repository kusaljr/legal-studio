#import <Foundation/Foundation.h>

// Hands a file that arrived to the app, which copies it to its client.
void legal_arrived(NSString *path, NSString *name, uint64_t client);

// The kinds of file a client can have, as extensions.
NSSet<NSString *> *legal_known_types(void);
