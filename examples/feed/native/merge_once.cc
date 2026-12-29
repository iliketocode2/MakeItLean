// `merge_page` in the form that `mil native` can call: two lists that fall. The program does not need this file.
#include <vector>

#include "merge.hh"
#include "mil_native.h"

size_t merge_once(const uint32_t *a, size_t na, const uint32_t *b, size_t nb, uint32_t *out, size_t) {
    std::vector<uint32_t> rising(nb);
    for (size_t i = 0; i < nb; i++) rising[nb - 1 - i] = b[i];
    return merge_page(a, na, rising.data(), rising.data() + nb, out);
}
