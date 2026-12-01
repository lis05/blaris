#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

CC_BIN="${CC:-cc}"

echo "==> Building hybrid CLI ($CC_BIN)"
make -C cli clean >/dev/null
make -C cli CC="$CC_BIN" CFLAGS="-O3 -DNDEBUG -Wall -Wextra -Werror" >/dev/null

FILES=(bench/data/*)
TOTAL_FILES=${#FILES[@]}
TOTAL_RUNS=0
TOTAL_SLICES=0

echo "==> Testing $TOTAL_FILES files x 9 levels (full + slices)"
for f in "${FILES[@]}"; do
    [ -f "$f" ] || continue
    fsize=$(wc -c < "$f")

    for L in 1 2 3 4 5 6 7 8 9; do
        ./cli/blaris -"$L" "$f" "$TMP_DIR/out.bl" >/dev/null

        # Full-file decompression
        ./cli/blaris -d -"$L" "$TMP_DIR/out.bl" "$TMP_DIR/full.bin" >/dev/null
        cmp -s "$f" "$TMP_DIR/full.bin" || {
            echo "FAIL: full mismatch for $f level $L" >&2
            exit 1
        }
        TOTAL_RUNS=$((TOTAL_RUNS + 1))

        # Slice decompression
        if [ "$fsize" -gt 0 ]; then
            s1_off=0
            s1_len=1

            s2_off=$((fsize / 3))
            s2_len=$((fsize - s2_off))
            [ "$s2_len" -gt 16 ] && s2_len=16

            s3_off=$((fsize / 2))
            s3_len=$((fsize - s3_off))
            [ "$s3_len" -gt 64 ] && s3_len=64

            s4_len=256
            [ "$s4_len" -gt "$fsize" ] && s4_len="$fsize"
            s4_off=$((fsize - s4_len))

            for spec in "$s1_off:$s1_len" "$s2_off:$s2_len" "$s3_off:$s3_len" "$s4_off:$s4_len"; do
                off="${spec%%:*}"
                cnt="${spec##*:}"
                [ "$cnt" -gt 0 ] || continue
                ./cli/blaris -d -"$L" --offset "$off" --size "$cnt" "$TMP_DIR/out.bl" "$TMP_DIR/slice.bin" >/dev/null
                dd if="$f" of="$TMP_DIR/ref.bin" bs=1 skip="$off" count="$cnt" status=none
                cmp -s "$TMP_DIR/ref.bin" "$TMP_DIR/slice.bin" || {
                    echo "FAIL: slice mismatch for $f level $L (offset=$off size=$cnt)" >&2
                    exit 1
                }
                TOTAL_SLICES=$((TOTAL_SLICES + 1))
            done
        fi
    done
done

echo "==> Testing C-array output (--sym ci_test)"
SAMPLE="${FILES[0]}"
./cli/blaris -6 -c --sym ci_test "$SAMPLE" "$TMP_DIR/payload.c" >/dev/null
cat << 'EOF' > "$TMP_DIR/harness.c"
#define BLARIS_LEVEL 6
#include "blaris.h"
#include "blaris-decompress.c"
#include "payload.c"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 2) return 1;
    if (((uintptr_t)ci_test % 4) != 0) {
        fprintf(stderr, "unaligned payload\n");
        return 1;
    }
    uint8_t *out = malloc(ci_test_origlen > 0 ? ci_test_origlen : 1);
    if (!out) return 1;
    struct Decoder dec;
    struct Checkpoint cp = {0};
    if (blaris_init((const uint32_t *)ci_test, (uint32_t)ci_test_len, &dec) != 0) { free(out); return 1; }
    if (blaris_decompress(&dec, 0, out, (uint32_t)ci_test_origlen, &cp) != 0) { free(out); return 1; }
    FILE *f = fopen(argv[1], "wb");
    if (!f) { free(out); return 1; }
    fwrite(out, 1, ci_test_origlen, f);
    fclose(f);
    free(out);
    return 0;
}
EOF
"$CC_BIN" -std=c11 -O2 -Wall -Wextra -pedantic -Iinclude -Isrc -I"$TMP_DIR" "$TMP_DIR/harness.c" -o "$TMP_DIR/harness"
"$TMP_DIR/harness" "$TMP_DIR/c_out.bin"
cmp -s "$SAMPLE" "$TMP_DIR/c_out.bin" || {
    echo "FAIL: C-array round-trip mismatch for $SAMPLE" >&2
    exit 1
}

echo "==> Testing STATIC=1 build"
make -C cli clean >/dev/null
make -C cli CC="$CC_BIN" STATIC=1 CFLAGS="-O3 -DNDEBUG -Wall -Wextra -Werror -DBLARIS_LEVEL=3" >/dev/null
./cli/blaris "$SAMPLE" "$TMP_DIR/static.bl" >/dev/null
./cli/blaris -d "$TMP_DIR/static.bl" "$TMP_DIR/static.bin" >/dev/null
cmp -s "$SAMPLE" "$TMP_DIR/static.bin" || {
    echo "FAIL: static build round-trip mismatch for $SAMPLE" >&2
    exit 1
}

echo "==> Testing BLARIS_SAFE_MODE=0 (unsafe mode) compatibility"
make -C cli clean >/dev/null
make -C cli CC="$CC_BIN" STATIC=1 CFLAGS="-O3 -DNDEBUG -Wall -Wextra -Werror -DBLARIS_LEVEL=3 -DBLARIS_SAFE_MODE=0" >/dev/null
./cli/blaris -d "$TMP_DIR/static.bl" "$TMP_DIR/unsafe_full.bin" >/dev/null
cmp -s "$SAMPLE" "$TMP_DIR/unsafe_full.bin" || {
    echo "FAIL: unsafe mode full round-trip mismatch for $SAMPLE" >&2
    exit 1
}
SAMPLE_SIZE=$(wc -c < "$SAMPLE")
if [ "$SAMPLE_SIZE" -gt 64 ]; then
    ./cli/blaris -d --offset 17 --size 48 "$TMP_DIR/static.bl" "$TMP_DIR/unsafe_slice.bin" >/dev/null
    dd if="$SAMPLE" of="$TMP_DIR/unsafe_ref.bin" bs=1 skip=17 count=48 status=none
    cmp -s "$TMP_DIR/unsafe_ref.bin" "$TMP_DIR/unsafe_slice.bin" || {
        echo "FAIL: unsafe mode slice mismatch for $SAMPLE" >&2
        exit 1
    }
fi

echo "==> Testing BLARIS_SAFE_MODE=1 structural verification"
cat << 'EOF' > "$TMP_DIR/safe_test.c"
#include "blaris-compress.c"
#include "blaris-decompress.c"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void write_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static uint32_t read_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void expect_init_fail(const uint8_t *comp, uint32_t len, const char *label) {
    struct Decoder dec;
    uint32_t *aligned = malloc(len > 0 ? ((len + 3u) & ~3u) : 4u);
    assert(aligned != NULL);
    if (len > 0) {
        memcpy(aligned, comp, len);
    }
    int rc = blaris_init(aligned, len, &dec);
    if (rc == 0) {
        fprintf(stderr, "FAIL: blaris_init unexpectedly succeeded for %s\n", label);
        exit(1);
    }
    free(aligned);
}

#if BLARIS_CHECKPOINTS_SPREAD_LOG == 0
static void build_synthetic(uint8_t *buf, uint32_t *out_len, uint32_t uncomp_size,
                            const uint8_t *controls, uint32_t controls_len,
                            const uint8_t *literals, uint32_t literals_len,
                            const uint8_t *dist_bytes, uint32_t dist_len) {
    uint32_t metas_off = sizeof(struct Header);
    uint32_t controls_off = metas_off;
    uint32_t literals_off = controls_off + controls_len;
    uint32_t dist_off = (literals_off + literals_len + 3u) & ~3u;
    uint32_t total = dist_off + dist_len;

    memset(buf, 0, total);
    write_u32(buf + 0, metas_off);
    write_u32(buf + 4, controls_off);
    write_u32(buf + 8, literals_off);
    write_u32(buf + 12, dist_off);
    write_u32(buf + 16, uncomp_size);
    write_u32(buf + 20, total);
    buf[24] = BLARIS_STREAM_OFFSET_SIZE;
    buf[25] = BLARIS_DISTANCE_ALIGN_LOG;
    buf[26] = BLARIS_CHECKPOINTS_SPREAD_LOG;
    buf[27] = 0xA5;

    if (controls_len) memcpy(buf + controls_off, controls, controls_len);
    if (literals_len) memcpy(buf + literals_off, literals, literals_len);
    if (dist_len) memcpy(buf + dist_off, dist_bytes, dist_len);
    *out_len = total;
}
#endif

int main(int argc, char **argv) {
    assert(argc == 2);
    FILE *f = fopen(argv[1], "rb");
    assert(f != NULL);
    assert(fseek(f, 0, SEEK_END) == 0);
    long fsz = ftell(f);
    assert(fsz > 0);
    assert(fseek(f, 0, SEEK_SET) == 0);
    size_t orig_len = (size_t)fsz;
    uint8_t *orig = malloc(orig_len);
    assert(orig != NULL);
    assert(fread(orig, 1, orig_len, f) == orig_len);
    fclose(f);

    size_t bound = blaris_compress_bound(orig_len);
    uint8_t *comp = malloc(bound);
    assert(comp != NULL);
    size_t comp_len = bound;
    assert(blaris_compress(orig, orig_len, comp, &comp_len) == 0);

    // 1. Valid non-empty payload + boundary checks
    struct Decoder dec;
    assert(blaris_init((const uint32_t *)comp, (uint32_t)comp_len, &dec) == 0);
    uint8_t *out = malloc(orig_len);
    assert(out != NULL);
    struct Checkpoint cp = {0};
    assert(blaris_decompress(&dec, 0, out, (uint32_t)orig_len, &cp) == 0);
    assert(memcmp(orig, out, orig_len) == 0);
    assert(blaris_decompress(&dec, (uint32_t)orig_len, out, 0, &cp) == 0);
    assert(blaris_decompress(&dec, (uint32_t)orig_len, out, 1, &cp) != 0);
    assert(blaris_decompress(&dec, (uint32_t)orig_len + 1u, out, 0, &cp) != 0);
    assert(blaris_decompress(&dec, 0, out, (uint32_t)orig_len + 1u, &cp) != 0);
    assert(blaris_decompress(&dec, 10, out, UINT32_MAX, &cp) != 0);

    // 2. Valid empty (0-byte) payload
    size_t empty_bound = blaris_compress_bound(0);
    uint8_t *empty_comp = malloc(empty_bound);
    assert(empty_comp != NULL);
    size_t empty_len = empty_bound;
    assert(blaris_compress(orig, 0, empty_comp, &empty_len) == 0);
    struct Decoder empty_dec;
    assert(blaris_init((const uint32_t *)empty_comp, (uint32_t)empty_len, &empty_dec) == 0);
    struct Checkpoint empty_cp = {0};
    uint8_t dummy = 0;
    assert(blaris_decompress(&empty_dec, 0, &dummy, 0, &empty_cp) == 0);
    assert(blaris_decompress(&empty_dec, 0, &dummy, 1, &empty_cp) != 0);
    free(empty_comp);

    // 3. Truncated lengths & header field rejections
    expect_init_fail(comp, 0, "len=0");
    expect_init_fail(comp, 31, "len=31");
    expect_init_fail(comp, (uint32_t)comp_len - 1u, "len=comp_len-1");

    uint8_t *mut = malloc(comp_len + 16);
    assert(mut != NULL);

    memcpy(mut, comp, comp_len); mut[27] ^= 0xFFu;
    expect_init_fail(mut, (uint32_t)comp_len, "bad magic");

    memcpy(mut, comp, comp_len); write_u32(mut + 20, (uint32_t)comp_len + 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "bad compressed_size");

    memcpy(mut, comp, comp_len); write_u32(mut + 16, (uint32_t)orig_len + 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "uncompressed_size+1");

    memcpy(mut, comp, comp_len); write_u32(mut + 16, (uint32_t)orig_len - 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "uncompressed_size-1");

    memcpy(mut, comp, comp_len); mut[24]++;
    expect_init_fail(mut, (uint32_t)comp_len, "bad stream_offset_size");

    memcpy(mut, comp, comp_len); mut[25]++;
    expect_init_fail(mut, (uint32_t)comp_len, "bad distance_align_log");

    memcpy(mut, comp, comp_len); mut[26]++;
    expect_init_fail(mut, (uint32_t)comp_len, "bad checkpoints_spread_log");

    uint32_t metas_off = read_u32(comp + 0);
    (void)metas_off;
    uint32_t controls_off = read_u32(comp + 4);
    uint32_t literals_off = read_u32(comp + 8);
    uint32_t dist_off = read_u32(comp + 12);

#if BLARIS_CHECKPOINTS_SPREAD_LOG > 0
    memcpy(mut, comp, comp_len); write_u32(mut + 0, 16);
    expect_init_fail(mut, (uint32_t)comp_len, "metas_offset=16");

    memcpy(mut, comp, comp_len); write_u32(mut + 4, metas_off - 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "controls_offset<metas_offset");

    memcpy(mut, comp, comp_len); write_u32(mut + 0, metas_off + 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "bad checkpoint table size");

    if (metas_off > sizeof(struct Header)) {
        memcpy(mut, comp, comp_len); mut[sizeof(struct Header)] ^= 0x01u;
        expect_init_fail(mut, (uint32_t)comp_len, "corrupt checkpoint offset");
    }
    if (controls_off > metas_off) {
        memcpy(mut, comp, comp_len); mut[metas_off] ^= 0x01u;
        expect_init_fail(mut, (uint32_t)comp_len, "corrupt checkpoint meta");
    }
#endif

    memcpy(mut, comp, comp_len); write_u32(mut + 4, 16);
    expect_init_fail(mut, (uint32_t)comp_len, "controls_offset=16");

    memcpy(mut, comp, comp_len); write_u32(mut + 8, controls_off - 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "literals_offset<controls_offset");

    memcpy(mut, comp, comp_len); write_u32(mut + 12, literals_off - 1u);
    expect_init_fail(mut, (uint32_t)comp_len, "distances_offset<literals_offset");

    memcpy(mut, comp, comp_len); write_u32(mut + 12, (uint32_t)comp_len + 4u);
    expect_init_fail(mut, (uint32_t)comp_len, "distances_offset>comp_len");

    if (dist_off < comp_len) {
        memcpy(mut, comp, comp_len); write_u32(mut + 12, dist_off | 1u);
        expect_init_fail(mut, (uint32_t)comp_len, "unaligned distances_offset");
    }

    // 4. Synthetic token-level edge cases (checkpoint-free mode).
#if BLARIS_CHECKPOINTS_SPREAD_LOG == 0
    uint8_t syn[128];
    uint32_t syn_len = 0;

    // Match at position 0 (distance >= 1 > cp.position == 0)
    uint8_t m_ctrl[1] = {0x00u | 0x10u};  // match len=1, dbits=0 (dist=1<<ALIGN)
    uint8_t zeros4[4] = {0, 0, 0, 0};
    build_synthetic(syn, &syn_len, 1, m_ctrl, 1, NULL, 0, zeros4, 4);
    expect_init_fail(syn, syn_len, "match distance > position 0");

    // Match with truncated distances (< 4 bytes)
    uint8_t lit_then_match[2] = {0x00u, 0x10u};  // lit 1, then match len=1 dbits=0
    uint8_t lit1[1] = {'A'};
    build_synthetic(syn, &syn_len, 2, lit_then_match, 2, lit1, 1, zeros4, 2);
    expect_init_fail(syn, syn_len, "truncated distances < 4");

    // Excess literals (num_literals - cp.literal > 3)
    uint8_t l_ctrl[1] = {0x00u};  // lit 1
    uint8_t lits5[5] = {'A', 'B', 'C', 'D', 'E'};
    build_synthetic(syn, &syn_len, 1, l_ctrl, 1, lits5, 5, zeros4, 4);
    expect_init_fail(syn, syn_len, "excess literals > 3");

    // Truncated literals (num_literals < cp.literal)
    uint8_t l4_ctrl[4] = {0x00u, 0x00u, 0x00u, 0x00u};
    build_synthetic(syn, &syn_len, 4, l4_ctrl, 4, NULL, 0, zeros4, 4);
    expect_init_fail(syn, syn_len, "truncated literals");
#endif

    // 5. Single-byte mutation safety sweep across every byte of compressed payload
    for (size_t i = 0; i < comp_len; i++) {
        memcpy(mut, comp, comp_len);
        mut[i] ^= 0x55u;
        struct Decoder mdec;
        if (blaris_init((const uint32_t *)mut, (uint32_t)comp_len, &mdec) == 0) {
            uint8_t *mout = malloc(mdec.uncompressed_size > 0 ? mdec.uncompressed_size : 1u);
            assert(mout != NULL);
            struct Checkpoint mcp = {0};
            assert(blaris_decompress(&mdec, 0, mout, mdec.uncompressed_size, &mcp) == 0);
            free(mout);
        }
    }

    free(mut);
    free(out);
    free(comp);
    free(orig);
    return 0;
}
EOF
for L in 6 9; do
    "$CC_BIN" -std=c11 -O2 -Wall -Wextra -Werror -DBLARIS_LEVEL="$L" -Iinclude -Isrc "$TMP_DIR/safe_test.c" -o "$TMP_DIR/safe_test_l$L"
    "$TMP_DIR/safe_test_l$L" "$SAMPLE"
done

echo "==> Rebuilding default hybrid CLI"
make -C cli clean >/dev/null
make -C cli CC="$CC_BIN" >/dev/null

echo "PASS: $TOTAL_RUNS full-file runs, $TOTAL_SLICES slice runs, C-array, STATIC=1, unsafe mode, and safe mode verification all passed."
