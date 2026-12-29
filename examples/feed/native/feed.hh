// The feed: which posts a user sees. Feed.Spec.feed says what is right; FeedImpl.feed is the design of the fast one.
#pragma once
#include <cstddef>
#include <cstdint>
#include <vector>

constexpr size_t kPageSize = 20;

struct Tables {
    std::vector<uint32_t> authors, times;  // of each post, in the order they were stored

    // The index (`byAuthor` in the design): the posts of author who[i] are ids[start[i]] to ids[start[i + 1] - 1],
    // the oldest first. Used only if in_order, the fact that the proof needs.
    bool in_order = false;
    std::vector<uint32_t> who, start, ids;
    void make_index();
};

// The newest posts by `follows` before the time `before`, at most kPageSize. Returns how many.
size_t feed(const Tables &t, const uint32_t *follows, size_t n, uint32_t before, uint32_t *out);
