#pragma once

#include <cstdint>

namespace fvp {
// MDK 0.38's nonzero prepare completes through FrameReader::seekComplete.
// Its boost pointer can refer to a load-frame local whose lifetime has ended,
// overlapping the callback's own stack. Only the initial load (request == 0)
// owns a writable boost flag. Never dereference it on the seek-completion path,
// including when a synchronous Dart reply requests a different boost value.
inline void applyPrepareBoost(int64_t requestedPosition, bool* nativeBoost,
                              bool value) {
    if (requestedPosition == 0 && nativeBoost)
        *nativeBoost = value;
}
} // namespace fvp
