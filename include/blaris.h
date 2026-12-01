// Copyright (c) 2026 Ihor Lukianow
// SPDX-License-Identifier: MIT OR Apache-2.0

#ifndef BLARIS_H
#define BLARIS_H
// The only include
#include <stdint.h>

#include "config.h"

#define BLARIS_VERSION "v3.0.0"

/* ============================ Configuration ============================ */
/*
 * This is common configuration for both encoder and decoder. Encoder-only config
 * can be found it its respective source file.
 */

/*
 * How many bytes will be used to store offsets within streams.
 *
 * Setting this value to lower numbers (2 and 3) will decrease memory used by
 * checkpoints, but will also restrict how large the uncompressed payload can be.
 */
#ifndef BLARIS_STREAM_OFFSET_SIZE
#    define BLARIS_STREAM_OFFSET_SIZE 4
#endif

#if BLARIS_STREAM_OFFSET_SIZE < 2 || BLARIS_STREAM_OFFSET_SIZE > 4
#    error "BLARIS_STREAM_OFFSET_SIZE must be 2, 3, or 4"
#endif

/* Log of alignment of distances for matches.
 *
 * If set to a positive number X, any match identified in the payload must have its
 * distance be aligned to 1 << X.
 *
 * Setting this value to bigger numbers may decrease compression ratio, while
 * increasing the range of the matches.
 */
#ifndef BLARIS_DISTANCE_ALIGN_LOG
#    define BLARIS_DISTANCE_ALIGN_LOG 0
#endif

#if BLARIS_DISTANCE_ALIGN_LOG < 0 || BLARIS_DISTANCE_ALIGN_LOG > 30
#    error "BLARIS_DISTANCE_ALIGN_LOG must be between 0 and 30"
#endif

/*
 * Log of distance between checkpoints.
 *
 * There will be approximately size(uncompressed payload) >>
 * BLARIS_CHECKPOINTS_SPREAD_LOG checkpoints embedded into the final payload.
 *
 * Setting this value to smaller numbers will increase the size of the final payload,
 * but will speed up decompression. Value of 0 will completely disable checkpoints.
 */
#ifndef BLARIS_CHECKPOINTS_SPREAD_LOG
#    define BLARIS_CHECKPOINTS_SPREAD_LOG 10
#endif

#if BLARIS_CHECKPOINTS_SPREAD_LOG < 0 || BLARIS_CHECKPOINTS_SPREAD_LOG > 30
#    error "BLARIS_CHECKPOINTS_SPREAD_LOG must be between 0 and 30"
#endif

/*
 * Distance threshold below which the decoder walks directly instead of switching
 * to a closer checkpoint. Don't change it.
 */
#ifndef BLARIS_CLOSE_WALK_DISTANCE
#    define BLARIS_CLOSE_WALK_DISTANCE 32
#endif

#if BLARIS_CLOSE_WALK_DISTANCE < 0 || BLARIS_CLOSE_WALK_DISTANCE > 255
#    error "BLARIS_CLOSE_WALK_DISTANCE must be between 0 and 255"
#endif

/*
 * Toggle safe mode. If enabled, blaris_init() will verify the structural integrity
 * of the payload, making sure no blaris_decompress() call will cause an OOB read.
 * Adds additional code, so disable for smaller Flash footprint.
 */
#ifndef BLARIS_SAFE_MODE
#    define BLARIS_SAFE_MODE 1
#endif

/* ============================ End of configuration ============================ */

/*
 * Blaris format description.
 *
 * [Header] [Checkpoints] [Controls] [Literals] [Distances]
 *
 * 1. Header
 * Header contains offsets in bytes to the checkpoint meta stream, control stream,
 * literal stream and distance stream within the compressed payload. All values are
 * 4-byte integers. Additionally, the header also contains all relevant compile-time
 * parameters that were used during compression.
 *
 * Header layout (total size 32 bytes):
 *     0x0              offset to checkpoint meta stream (4 bytes)
 *     0x4              offset to controls stream (4 bytes)
 *     0x8              offset to literals stream (4 bytes)
 *     0xC              offset to distances stream (4 bytes)
 *     0x10             size of the original payload (4 bytes)
 *     0x14             size of the compressed payload (4 bytes)
 *     0x18             BLARIS_STREAM_OFFSET_SIZE (1 byte)
 *     0x19             BLARIS_DISTANCE_ALIGN_LOG (1 byte)
 *     0x1A             BLARIS_CHECKPOINTS_SPREAD_LOG (1 byte)
 *     0x1B             magic byte, must be 0xA5
 *     0x1C             reserved (4 bytes)
 *
 * 2. Checkpoints
 * Checkpoints are stored as 2 separate streams:
 * [Offsets] [Meta]
 *
 * Offsets is an interleaved array of (control_offset, literal_offset,
 * distance_offset) triplets, where each value is BLARIS_STREAM_OFFSET_SIZE bytes
 * wide. These store where the encoder was in the compressed payload during the
 * checkpoint's creation. Distance offset identifies the byte, and together with
 * meta's bits 5..7 they identify the first bit of the distance.
 *
 * Meta is a 1-byte stream where the first 5 bits (bits 0..4) identify how far to
 * the right the checkpoint is from its intended position checkpoint_index <<
 * BLARIS_CHECKPOINTS_SPREAD_LOG (0..31). The next 3 bits (bits 5..7) are the bit
 * offset within the byte offset stored in distance_offset where the first bit of
 * the distance of the checkpoint begins.
 *
 * N checkpoints take exactly N * (1 + 3 * BLARIS_STREAM_OFFSET_SIZE) bytes of space.
 * For a file of size L, there will be exactly N = 2 + (L - 1) >>
 * BLARIS_CHECKPOINTS_SPREAD_LOG checkpoints stored.
 *
 * 3. Controls
 * Controls are a 1-byte stream where each control defines whether the token is a
 * match or a literals run. Token lengths are indexed from TOKEN_LENGTHS[16] =
 * {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 20, 24, 32}.
 *
 * A literal run has length TOKEN_LENGTHS[c] (1..32) and is encoded as control
 * value 0 through 15.
 *
 * A match consists of two properties: length and number of explicit distance bits.
 * Match length is TOKEN_LENGTHS[c >> 4] (2..32), and explicit distance_bits is
 * c & 0xF (0..15), yielding 240 unique combinations encoded as values 16..255.
 *
 * 4. Literals
 * Literals are 1-byte stream made of all literal runs.
 *
 * 5. Distances
 * Distances are a bit-packed stream of the lower distance_bits explicit bits of
 * each aligned distance, with an implicit leading 1 bit:
 * distance = ((1 << distance_bits) | explicit_bits) << BLARIS_DISTANCE_ALIGN_LOG.
 */

/* control -> length */
#if defined(__GNUC__) || defined(__clang__)
__attribute__((unused))
#endif
static const uint8_t TOKEN_LENGTHS[16] = {1, 2,  3,  4,  5,  6,  7,  8,
                                          9, 10, 12, 14, 16, 20, 24, 32};

/* length -> control */
#ifdef BLARIS_COMPRESS
static const uint8_t INVERTED_TOKEN_LENGTHS[33] = {
    255, 0,   1,   2,  3,   4,   5,   6,  7,   8,   9,   255, 10,  255, 11,  255, 12,
    255, 255, 255, 13, 255, 255, 255, 14, 255, 255, 255, 255, 255, 255, 255, 15};
#endif

struct Header {
    uint32_t metas_offset;
    uint32_t controls_offset;
    uint32_t literals_offset;
    uint32_t distances_offset;
    uint32_t uncompressed_size;
    uint32_t compressed_size;
    uint8_t  stream_offset_size;
    uint8_t  distance_align_log;
    uint8_t  checkpoints_spread_log;
    uint8_t  magic;
    uint8_t  resv[4];
};

_Static_assert(sizeof(struct Header) == 32, "Header must have size 32");

struct Decoder {
#if BLARIS_CHECKPOINTS_SPREAD_LOG > 0
    const uint8_t* metas_ptr;
#    if BLARIS_STREAM_OFFSET_SIZE == 2
    const uint16_t* offsets_ptr;
#    elif BLARIS_STREAM_OFFSET_SIZE == 4
    const uint32_t* offsets_ptr;
#    else
    const uint8_t* offsets_ptr;
#    endif
#endif
    const uint8_t*  controls_ptr;
    const uint8_t*  literals_ptr;
    const uint32_t* distances_ptr;
#if BLARIS_SAFE_MODE
    uint32_t uncompressed_size;
#endif
};

struct Checkpoint {
    uint32_t position;
    uint32_t control;
    uint32_t literal;
    uint32_t distance_bit;  // 512MiB total range.
};

#define ILOG2(num) (8 * sizeof(uint32_t) - 1 - __builtin_clz((uint32_t)(num)))

#define LITERALS_TO_CONTROL(count) (INVERTED_TOKEN_LENGTHS[count])
#define MATCH_TO_CONTROL(length, distance)            \
    (ILOG2((distance) >> BLARIS_DISTANCE_ALIGN_LOG) + \
     ((INVERTED_TOKEN_LENGTHS[length]) << 4))

#define CONTROL_LITERAL_BOUND 15
#define CONTROL_IS_LITERALS(c) ((c) > 15 ? 0 : TOKEN_LENGTHS[c])
#define CONTROL_TO_MATCH_LENGTH(c) (TOKEN_LENGTHS[(c) >> 4])
#define CONTROL_TO_MATCH_DISTANCE_BITS(c) ((c) & 0xF)

/*
 * Initialize decoder. Returns 0 on success.
 *
 * data must be aligned to 4.
 */
int blaris_init(const uint32_t* data, uint32_t len, struct Decoder* dec);

/*
 * Decompress a segment from the payload. Returns 0 on success.
 */
int blaris_decompress(const struct Decoder* dec, uint32_t offset, uint8_t* buffer,
                       uint32_t count, struct Checkpoint* cp);
#ifdef BLARIS_COMPRESS
#    include <stddef.h>

/* Minimal buffer size necessary to contain the compressed payload. */
size_t blaris_compress_bound(size_t length);

/* Compress data.
 *
 * Returns 0 on success.
 */
int blaris_compress(const uint8_t* data, size_t length, uint8_t* buffer,
                    size_t* buffer_length);
#endif
#endif

