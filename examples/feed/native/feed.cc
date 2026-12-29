#include "feed.hh"

#include <algorithm>
#include <numeric>

#include "mil_native.h"

void Tables::make_index() {
    size_t n = std::min(authors.size(), times.size());
    in_order = std::is_sorted(times.begin(), times.begin() + n);
    ids.resize(n);
    std::iota(ids.begin(), ids.end(), 0u);
    std::stable_sort(ids.begin(), ids.end(), [&](uint32_t a, uint32_t b) { return authors[a] < authors[b]; });
    who.clear();
    start.clear();
    for (size_t i = 0; i < n; i++)
        if (who.empty() || who.back() != authors[ids[i]]) {
            who.push_back(authors[ids[i]]);
            start.push_back(uint32_t(i));
        }
    start.push_back(uint32_t(n));
}

// The definition, for data that was not stored in order (`Feed.Spec.feed`).
static size_t slow(const Tables &t, const uint32_t *follows, size_t n, uint32_t before, uint32_t *out) {
    std::vector<uint32_t> found;
    for (size_t i = 0; i < std::min(t.authors.size(), t.times.size()); i++)
        if (t.times[i] < before && std::find(follows, follows + n, t.authors[i]) != follows + n) found.push_back(uint32_t(i));
    std::sort(found.begin(), found.end(), [&](uint32_t a, uint32_t b) {
        return t.times[a] != t.times[b] ? t.times[a] > t.times[b] : a > b;
    });
    size_t k = std::min(found.size(), kPageSize);
    std::copy_n(found.begin(), k, out);
    return k;
}

// `fast` in the design: merge the newest posts of each followed author, never keeping more than a page.
size_t feed(const Tables &t, const uint32_t *follows, size_t n, uint32_t before, uint32_t *out) {
    if (!t.in_order) return slow(t, follows, n, before, out);
    uint32_t page[kPageSize], merged[kPageSize];
    size_t size = 0;
    for (size_t f = 0; f < n; f++) {
        size_t w = size_t(std::lower_bound(t.who.begin(), t.who.end(), follows[f]) - t.who.begin());
        if (w == t.who.size() || t.who[w] != follows[f]) continue;
        const uint32_t *first = t.ids.data() + t.start[w];
        const uint32_t *next = std::partition_point(first, t.ids.data() + t.start[w + 1], [&](uint32_t id) { return t.times[id] < before; });
        size_t i = 0, k = 0;
        while (k < kPageSize && (i < size || next != first)) {
            if (next == first || (i < size && page[i] > next[-1])) merged[k++] = page[i++];
            else {
                if (i < size && page[i] == next[-1]) i++;  // followed twice
                merged[k++] = *--next;
            }
        }
        std::copy_n(merged, k, page);
        size = k;
    }
    std::copy_n(page, size, out);
    return size;
}

// The same function on tables of its own, for `mil native`.
size_t feed_once(const uint32_t *authors, size_t na, const uint32_t *times, size_t nt, const uint32_t *follows, size_t nf,
                 uint32_t before, uint32_t *out, size_t) {
    Tables t;
    t.authors.assign(authors, authors + na);
    t.times.assign(times, times + nt);
    t.make_index();
    return feed(t, follows, nf, before, out);
}
