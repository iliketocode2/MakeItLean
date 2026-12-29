/* Written by `mil native` from native.json. Do not edit. */
#ifndef MIL_NATIVE_H
#define MIL_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* AppName.Spec.largestRise */
uint32_t largest_rise(const uint32_t *, size_t);
/* AppNameImpl.step */
size_t rise_step(uint32_t, uint32_t, uint32_t, uint32_t *, size_t);
#ifdef __cplusplus
}
#endif
#endif
