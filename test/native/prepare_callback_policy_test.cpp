#include "../../packages/fvp/lib/src/prepare_callback_policy.h"

#include <cassert>

int main() {
    bool boost = false;
    fvp::applyPrepareBoost(0, &boost, true);
    assert(boost);
    fvp::applyPrepareBoost(0, &boost, false);
    assert(!boost);
    fvp::applyPrepareBoost(0, nullptr, true);

    // Seek completion must not touch even a non-null pointer. In MDK 0.38
    // this may alias a callback stack local, including its stack canary.
    boost = false;
    fvp::applyPrepareBoost(1, &boost, true);
    assert(!boost);
    boost = true;
    fvp::applyPrepareBoost(2000, &boost, false);
    assert(boost);
    auto* inaccessible = reinterpret_cast<bool*>(uintptr_t{1});
    fvp::applyPrepareBoost(1, inaccessible, true);
    fvp::applyPrepareBoost(2000, inaccessible, false);
    fvp::applyPrepareBoost(-1, inaccessible, true);
}
