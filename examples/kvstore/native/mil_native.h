/* Written by `mil native` from native.json. Do not edit. */
#ifndef MIL_NATIVE_H
#define MIL_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* LeanKV.Spec.crc32c */
uint32_t crc32c(const uint8_t *, size_t);
/* LeanKV.Spec.crc32c */
uint32_t crc32c_sse42(const uint8_t *, size_t);
#ifdef __cplusplus
}
#endif
#endif
