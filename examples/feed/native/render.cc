// The body of a response: [31,7]
#include <cstring>
#include <string>

#include "mil_native.h"

size_t render(const uint32_t *ids, size_t n, uint8_t *out, size_t) {
    std::string s = "[";
    for (size_t i = 0; i < n; i++) {
        if (i > 0) s += ",";
        s += std::to_string(ids[i]);
    }
    s += "]";
    std::memcpy(out, s.data(), s.size());
    return s.size();
}
