#include <stdint.h>
#include <blaris.h>

#include "../src/blaris-decompress.c"

static struct Checkpoint cp;
static struct Decoder dec;

int decompressor_reset(void) {
    cp = (struct Checkpoint){0};
    return 0;
}

int decompressor_init(const uint32_t *aligned_payload, uint32_t size) {
    if (blaris_init(aligned_payload, size, &dec) != 0) {
        return -1;
    }
    decompressor_reset();
    return 0;
}

int decompressor_slice(uint32_t offset, uint32_t size, uint8_t *buffer) {
    return blaris_decompress(&dec, offset, buffer, size, &cp);
}
