// Navo adaptation of Kelivo 2c9c19d, 2026-12-27. See ios/sandbox/NOTICE.
#import "KelivoISHFilesystem.h"
#include <stdlib.h>
#include <sys/stat.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/syslimits.h>

// Only the four per-command roots live here. External grants continue to use
// fakefs's global bind table and its read-only checks.
typedef struct {
    char guest[16];
    char host[PATH_MAX];
    bool readOnly;
} KelivoISHPathMapping;

NSData *KelivoISHCreateFilesystem(NSArray<NSDictionary<NSString *, id> *> *binds) {
    NSArray<NSString *> *roots = @[@"/workspace", @"/chat", @"/skills", @"/tmp"];
    KelivoISHPathMapping mappings[4] = {0};
    for (NSDictionary *bind in binds) {
        NSString *guest = bind[@"guest"];
        NSString *host = bind[@"host"];
        NSUInteger index = [roots indexOfObject:guest];
        if (index == NSNotFound || ![host isKindOfClass:NSString.class] ||
            ![host hasPrefix:@"/"] || [host rangeOfString:@"\0"].location != NSNotFound) return nil;
        if (realpath(host.fileSystemRepresentation, mappings[index].host) == NULL) return nil;
        mappings[index].readOnly = [bind[@"readOnly"] boolValue];
        strlcpy(mappings[index].guest, guest.UTF8String, sizeof(mappings[index].guest));
    }
    return [NSData dataWithBytes:mappings length:sizeof(mappings)];
}

static bool inside(const char *path, const char *root) {
    size_t n = strlen(root);
    return n > 0 && strncmp(path, root, n) == 0 && (path[n] == 0 || path[n] == '/');
}

bool KelivoISHReadOnlyPath(const char *guest, uint64_t context) {
    if (!context) return false;
    const KelivoISHPathMapping *mappings = (const void *)(uintptr_t)context;
    for (int i = 0; i < 4; i++) {
        if (inside(guest, mappings[i].guest)) return mappings[i].readOnly;
    }
    return false;
}

// Guest links are virtualized by fakefs. A native link in a mounted
// directory is not a guest link and must never redirect the host syscall.
static bool validHostPath(char *path, size_t rootLength) {
    if (path[rootLength] == 0) return true;
    for (char *part = path + rootLength + 1; *part;) {
        char *slash = strchr(part, '/');
        if (slash) *slash = 0;
        struct stat st;
        bool valid = strcmp(part, "..") != 0 &&
            (lstat(path, &st) == 0 ? !S_ISLNK(st.st_mode) : errno == ENOENT);
        if (slash) *slash = '/';
        if (!valid) return false;
        if (!slash) break;
        part = slash + 1;
    }
    return true;
}

static bool translate(const char *path, uint64_t context, char *out, size_t size, bool reverse) {
    if (!context || !size) return false;
    const KelivoISHPathMapping *mappings = (const void *)(uintptr_t)context;
    const KelivoISHPathMapping *best = NULL;
    size_t bestLength = 0;
    for (int i = 0; i < 4; i++) {
        const char *root = reverse ? mappings[i].host : mappings[i].guest;
        if (inside(path, root) && strlen(root) > bestLength) {
            best = &mappings[i];
            bestLength = strlen(root);
        }
    }
    if (!best) return false;
    const char *target = reverse ? best->guest : best->host;
    // An overlong translated path must fail, never fall back to a different FS.
    if ((size_t)snprintf(out, size, "%s%s", target, path + bestLength) >= size ||
        (!reverse && !validHostPath(out, strlen(target)))) out[0] = 0;
    return true;
}

bool KelivoISHTranslatePath(const char *guest, uint64_t context, char *out, size_t size) {
    return translate(guest, context, out, size, false);
}

bool KelivoISHReversePath(const char *host, uint64_t context, char *out, size_t size) {
    return translate(host, context, out, size, true);
}
