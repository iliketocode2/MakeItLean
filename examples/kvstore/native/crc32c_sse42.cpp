// CRC-32C with the processor's own instruction (x86-64 with SSE 4.2).
#include <cstring>
#include <nmmintrin.h>

uint32_t crc32c_sse42(const uint8_t *p, size_t n) {
    uint64_t c = 0xFFFFFFFFu;
    for (; n >= 8; p += 8, n -= 8) {
        uint64_t w;
        std::memcpy(&w, p, 8);
        c = _mm_crc32_u64(c, w);
    }
    for (; n > 0; p++, n--) c = _mm_crc32_u8(static_cast<uint32_t>(c), *p);
    return static_cast<uint32_t>(c) ^ 0xFFFFFFFFu;
}
