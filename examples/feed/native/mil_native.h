/* Written by `mil native` from native.json. Do not edit. */
#ifndef MIL_NATIVE_H
#define MIL_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Feed.Spec.feed */
size_t feed_once(const uint32_t *, size_t, const uint32_t *, size_t, const uint32_t *, size_t, uint32_t, uint32_t *, size_t);
/* Feed.Spec.followedBy */
size_t followed_once(const uint32_t *, size_t, const uint32_t *, size_t, uint32_t, uint32_t *, size_t);
/* Feed.Spec.render */
size_t render(const uint32_t *, size_t, uint8_t *, size_t);
/* FeedImpl.mergePage */
size_t merge_once(const uint32_t *, size_t, const uint32_t *, size_t, uint32_t *, size_t);
#ifdef __cplusplus
}
#endif
#endif
