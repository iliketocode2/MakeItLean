#include "follows.hh"

#include <algorithm>
#include <numeric>

#include "mil_native.h"

void Follows::make_index() {
    std::vector<uint32_t> rows(std::min(froms.size(), tos.size()));
    std::iota(rows.begin(), rows.end(), 0u);
    std::stable_sort(rows.begin(), rows.end(), [&](uint32_t a, uint32_t b) { return froms[a] < froms[b]; });
    for (uint32_t r : rows) {
        who.push_back(froms[r]);
        whom.push_back(tos[r]);
    }
}

std::span<const uint32_t> Follows::of(uint32_t user) {
    auto [first, last] = std::equal_range(who.begin(), who.end(), user);
    return {whom.data() + (first - who.begin()), size_t(last - first)};
}

// The same function on a table of its own, for `mil native`.
size_t followed_once(const uint32_t *froms, size_t nf, const uint32_t *tos, size_t nt, uint32_t user, uint32_t *out, size_t) {
    Follows t;
    t.froms.assign(froms, froms + nf);
    t.tos.assign(tos, tos + nt);
    t.make_index();
    auto found = t.of(user);
    std::copy(found.begin(), found.end(), out);
    return found.size();
}
