// Whom a user follows (Feed.Spec.followedBy).
#pragma once
#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

struct Follows {
    std::vector<uint32_t> froms, tos;  // rows of the follow table
    void make_index();  // after the rows are read

    // The users that `user` follows, in the order of the rows. Valid until the next call.
    std::span<const uint32_t> of(uint32_t user);

  private:
    std::vector<uint32_t> who, whom;  // the same rows, sorted by who follows
};
