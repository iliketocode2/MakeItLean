// `mergePage` in the design: the newest of two lists of post numbers, at most a page, a number in both once.
#pragma once
#include "feed.hh"

// The first list falls. The second is read from its end, `next`, down to `first`, because the index holds the oldest first.
// Returns how many numbers it wrote to `merged`.
static inline size_t merge_page(const uint32_t *page, size_t size, const uint32_t *first, const uint32_t *next, uint32_t *merged) {
    size_t i = 0, k = 0;
    while (k < kPageSize && (i < size || next != first)) {
        if (next == first || (i < size && page[i] > next[-1])) merged[k++] = page[i++];
        else {
            if (i < size && page[i] == next[-1]) i++;  // followed twice
            merged[k++] = *--next;
        }
    }
    return k;
}
