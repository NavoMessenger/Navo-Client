// Navo adaptation of Kelivo 2c9c19d, 2026-12-27. See ios/sandbox/NOTICE.
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Immutable per-process mappings. The owner must retain this data while any
/// guest thread group (including forked descendants) holds its bytes pointer.
NSData * _Nullable KelivoISHCreateFilesystem(NSArray<NSDictionary<NSString *, id> *> * _Nonnull binds);
bool KelivoISHReadOnlyPath(const char *guest, uint64_t context);
bool KelivoISHTranslatePath(const char *guest, uint64_t context, char *out, size_t size);
bool KelivoISHReversePath(const char *host, uint64_t context, char *out, size_t size);

NS_ASSUME_NONNULL_END
