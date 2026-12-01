# blaris

**Windowless Random-Access LZSS for Constrained Microcontrollers**

[![arXiv](https://img.shields.io/badge/arXiv-2611.22900-b31b1b.svg)](https://arxiv.org/abs/2611.22900)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/bd581d22cb464dee9c7200ce536bd030)](https://app.codacy.com/gh/lis05/blaris/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![CLI Tests](https://github.com/lis05/blaris/actions/workflows/cli.yml/badge.svg)](https://github.com/lis05/blaris/actions/workflows/cli.yml)
[![RV32IMC Performance](https://github.com/lis05/blaris/actions/workflows/perf.yml/badge.svg)](https://github.com/lis05/blaris/actions/workflows/perf.yml)

`blaris` is a windowless random-access LZSS decompressor designed for systems with very little
Flash and RAM memory. Because it is windowless, it never allocates a buffer in RAM to
resolve bytes; instead, the compressed payload is structured in a way which allows
the decompressor to walk it in both directions.

`blaris` should be used in workflows where some data is compressed once and
decompressed many times on the MCU. It supports super efficient partial decompression
(imagine decompressing a single record from a configuration table), as well as $O(n)$ full-file
decompression, although the latter is not the intended use case.

`blaris` is incredibly tiny in both Flash and RAM usage. Unlike traditional codecs
like `heatshrink` and `tamp`, `blaris` uses the exact same amount of memory regardless of
how large the input file is.

## Flash and RAM usage

| Codec | Flash (`.text` + `.rodata`) | Peak Stack | Static RAM (`.bss` + `.data`) | Total RAM |
| :--- | ---: | ---: | ---: | ---: |
| **`blaris`** | **984–1,352 B** | **64–72 B** | **32–40 B** | **96–112 B** |
| `heatshrink` | 1,300–1,464 B | 140–144 B | 66–16,450 B | 206–16,594 B |
| `lz0` | 1,344–1,364 B | 108 B | 36–16,404 B | 144–16,512 B |
| `tamp` | 2,238–3,246 B | 228–248 B | 292–16,424 B | 520–16,672 B |

`blaris` enables `BLARIS_SAFE_MODE=1` by default (full structural verification in `blaris_init()`); compiling with `-DBLARIS_SAFE_MODE=0` reduces pure Flash to ~518–690 B (~600–790 B with adapter) for trusted payloads.


## Performance note
Across the benchmark corpus (21 files: `.csv`, `.bin`, `.dtb`, `.c`, `.html`, etc.),
`blaris` is extremely fast when decompressing small slices (`<= 32 B`).
For larger slices, `blaris` stays very fast and delivers compression ratios comparable to or
beating `heatshrink` and `tamp`.

Benchmarks were compiled with Clang (`-Os`) for 32-bit RISC-V (**RV32IMC**) and run in `rv32emu` across 1,000 pseudorandom unaligned offsets per slice size. Because `heatshrink` and `tamp` only decode sequentially, they are wrapped in a block-indexing layer (`2^4` to `2^14 B` blocks).

### 1. Devicetree Blob — `zynq7000s.dtb` (15.2 KiB)
![Pareto Frontier on zynq7000s.dtb](bench/plots/readme_zynq7000s.dtb.png)

### 2. RTOS Configuration — `FreeRTOSConfig.h` (35.7 KiB)
![Pareto Frontier on FreeRTOSConfig.h](bench/plots/readme_FreeRTOSConfig.h.png)

### 3. Web Asset — `cp.html` (24.0 KiB)
![Pareto Frontier on cp.html](bench/plots/readme_cp.html.png)

### Hardware Check (ESP32-C3FN4 XIP)
> Note: tested on v1.0.0, not v1.1.0

To check whether SPI Flash wait states on real hardware disproportionately penalize `blaris`'s backward token walking, we also tested one balanced configuration of each codec (`blaris_o2_a0_s8_f1`, `heatshrink_b10_i16_w8_l4`, and `tamp_b10_w8_e1`) on a physical **ESP32-C3FN4** in direct-boot XIP mode (mapping both code and compressed payload to external quad-SPI Flash without copying either to SRAM). Overall hardware cycle counts increased by **29.3% (`1.29×`)** for `blaris`, compared to **+33.5% (`1.33×`)** for `heatshrink` and **+23.6% (`1.24×`)** for `tamp` (`1.51×` on 1 B reads for `blaris` due to cold cache-line fills, stabilizing at `1.30×–1.33×` for slices `>= 4 B`).

---

## Usage & C API

`blaris` can be used either with a predefined configuration or by tuning the
parameters for the specific use case. I highly recommend going with the latter, as
decompression speed and ratio are very dependent on the data, and while predefined
levels are fine, they might not give the best results.

9 configuration levels are supported, with `1` being the fastest and `9` compressing the
best. Levels `1` through `7` use
`src/blaris-compress-greedymaxhops.c` for compression, which is made for fast
decompression and deterministic worst-case latency. Specifically, a slice of size `L`
can be decompressed in `O(L * H * D/2)` time (with `s > 0`), where `H` is `BLARIS_MAX_HOPS` and `D`
is `1 << BLARIS_CHECKPOINTS_SPREAD_LOG`.

Levels `8` and `9` use a different compressor, `src/blaris-compress-optimal.c`, which is
designed to provide the best possible ratio. However, this method suffers from an
unconstrained number of hops any byte can take, and should not be used in systems
where latency predictability is of the highest importance.

If `BLARIS_LEVEL` is set to any number from `1` to `9` (identically on both compressor and decompressor), simply compile
`src/blaris-compress.c` as the compressor and `src/blaris-decompress.c` as the
decompressor. Predefined levels can be found in `include/config.h`.

If `BLARIS_LEVEL` is not defined, or is set to `0`, include either
`src/blaris-compress-optimal.c` or `src/blaris-compress-greedymaxhops.c` as the
compressor file. To tune parameters manually, check the defines in
`include/blaris.h`, `src/blaris-decompress.c`, and the chosen compressor.

> By default, setting `BLARIS_LEVEL` to `4` or `5` should be fine, as those levels are relatively
> fast and produce good compression ratios.

### Decompression Example (Target MCU)

Compile with `src/blaris-decompress.c` and `-DBLARIS_LEVEL=4` (matching the compressor):

```c
#define BLARIS_LEVEL 4
#include <blaris.h>

// Must be 4-byte aligned in Flash / XIP memory
extern const uint32_t compressed_payload[];
extern const uint32_t compressed_len;

static struct Decoder dec;
static struct Checkpoint cp;

int init_assets(void) {
    if (blaris_init(compressed_payload, compressed_len, &dec) != 0) {
        return -1;
    }
    cp = (struct Checkpoint){0};
    return 0;
}

// Read `size` bytes starting at uncompressed `offset` into `out_buf`
int read_slice(uint32_t offset, uint8_t *out_buf, uint32_t size) {
    return blaris_decompress(&dec, offset, out_buf, size, &cp);
}
```

### Compression Example (Host)

Compile and link with `src/blaris-compress.c` and `-DBLARIS_LEVEL=4`:

```c
#define BLARIS_LEVEL 4
#define BLARIS_COMPRESS
#include <blaris.h>

size_t max_len = blaris_compress_bound(input_len);
uint8_t *compressed = malloc(max_len);
size_t compressed_len = max_len;

if (blaris_compress(input_data, input_len, compressed, &compressed_len) == 0) {
    // `compressed` now holds `compressed_len` bytes of blaris payload
}
```

## CLI

A standalone host CLI is available in [`cli/`](cli/Makefile) with all 9 preset levels built in:

```bash
make -C cli
```

Usage:
```bash
# Compress to a binary file (default level 6)
./cli/blaris input.bin output.bl

# Compress at level 9 and emit a .c array with a custom symbol name
./cli/blaris -9 -c --sym asset_payload input.bin asset_payload.c

# Decompress (full file or random-access slice)
./cli/blaris -d -9 output.bl restored.bin
./cli/blaris -d -9 --offset 128 --size 64 output.bl slice.bin
```

## Running the Benchmarks & Plotting Scripts

Requires `clang` (with `riscv32-unknown-elf` support), `lld` (`ld.lld`), `llvm-size`, [`rv32emu`](https://github.com/sysprog21/rv32emu), and Python packages `matplotlib` and `numpy` (`PyQt5` optional for interactive `--all` plots; `esptool` and `pyserial` optional for ESP32-C3 runs).

```bash
# Run the full benchmark suite in rv32emu
python3 bench/run.py

# Summarize Flash, Stack, and Static RAM footprints
python3 bench/scripts/summary.py

# View per-file level tables in plain text in the terminal
python3 bench/scripts/generate_tables.py --dataset FreeRTOSConfig.h --slice 32

# Plot Pareto frontier for a dataset and slice size (e.g., s=5 -> 32 B)
python3 bench/scripts/compare.py zynq7000s.dtb 5
```

---

## License

Licensed under either of

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or http://www.apache.org/licenses/LICENSE-2.0)
- MIT license ([LICENSE-MIT](LICENSE-MIT) or http://opensource.org/licenses/MIT)

at your option.

## Benchmarking

Detailed per-file comparisons across all 21 corpus datasets at slice sizes of **4 B**, **32 B**, and **256 B**.
For each slice size, all 9 `blaris` preset levels (`L9` tightest to `L1` fastest) are grouped with the most lightweight (lowest RAM usage) `heatshrink`, `tamp`, and `lz0` configuration that achieves the same or better compression ratio (`ratio <= blaris_ratio`, tie-breaking by lowest decompression cycles; if none reaches that ratio, the best-ratio configuration for that codec is shown as a fallback and marked with `*`).

<details>
<summary><strong><code>FreeRTOSConfig.h</code></strong> (36,522 B)</summary>

![FreeRTOSConfig.h — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_FreeRTOSConfig.h.png)

#### `FreeRTOSConfig.h` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.41%** | **107,910 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 896,925 cyc | x8.31 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 674,780 cyc | x6.25 | 8,480 B |
| `lz0_b14` | 32.89%* | 256,940 cyc | x2.38 | 16,512 B |
| | | | | |
| **`L8`** | **30.10%** | **14,015 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 896,925 cyc | x64.0 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 674,780 cyc | x48.1 | 8,480 B |
| `lz0_b14` | 32.89%* | 256,940 cyc | x18.3 | 16,512 B |
| | | | | |
| **`L7`** | **33.37%** | **5,688 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 896,925 cyc | x158 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 674,780 cyc | x119 | 8,480 B |
| `lz0_b14` | 32.89% | 256,940 cyc | x45.2 | 16,512 B |
| | | | | |
| **`L6`** | **38.95%** | **1,122 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 38.64% | 889,849 cyc | x793 | 4,290 B |
| `tamp_b13_w10_e1` | 38.84% | 309,167 cyc | x276 | 1,312 B |
| `lz0_b13` | 35.55% | 133,968 cyc | x119 | 8,320 B |
| | | | | |
| **`L5`** | **43.53%** | **770 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 43.27% | 965,119 cyc | x1,254 | 1,214 B |
| `tamp_b12_w9_e1` | 42.83% | 156,550 cyc | x203 | 800 B |
| `lz0_b12` | 39.40% | 71,590 cyc | x93.0 | 4,224 B |
| | | | | |
| **`L4`** | **49.59%** | **578 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 49.21% | 263,036 cyc | x455 | 702 B |
| `tamp_b11_w9_e0` | 48.37% | 81,866 cyc | x142 | 776 B |
| `lz0_b11` | 44.22% | 36,419 cyc | x63.0 | 2,176 B |
| | | | | |
| **`L3`** | **58.70%** | **415 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 58.68% | 551,420 cyc | x1,330 | 446 B |
| `tamp_b11_w8_e0` | 57.19% | 80,478 cyc | x194 | 520 B |
| `lz0_b10` | 51.04% | 18,356 cyc | x44.3 | 1,152 B |
| | | | | |
| **`L2`** | **72.90%** | **345 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 72.15% | 43,871 cyc | x127 | 318 B |
| `tamp_b8_w8_e0` | 67.58% | 13,486 cyc | x39.1 | 520 B |
| `lz0_b8` | 72.51% | 4,659 cyc | x13.5 | 384 B |
| | | | | |
| **`L1`** | **81.46%** | **303 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 80.47% | 46,191 cyc | x152 | 254 B |
| `tamp_b7_w8_e0` | 75.48% | 8,679 cyc | x28.6 | 520 B |
| `lz0_b8` | 72.51% | 4,659 cyc | x15.4 | 384 B |

#### `FreeRTOSConfig.h` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.41%** | **569,510 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 727,806 cyc | x1.28 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 366,250 cyc | x0.64 | 8,480 B |
| `lz0_b14` | 32.89%* | 256,213 cyc | x0.45 | 16,512 B |
| | | | | |
| **`L8`** | **30.10%** | **101,072 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 727,806 cyc | x7.20 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 366,250 cyc | x3.62 | 8,480 B |
| `lz0_b14` | 32.89%* | 256,213 cyc | x2.53 | 16,512 B |
| | | | | |
| **`L7`** | **33.37%** | **36,997 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 727,806 cyc | x19.7 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 366,250 cyc | x9.90 | 8,480 B |
| `lz0_b14` | 32.89% | 256,213 cyc | x6.93 | 16,512 B |
| | | | | |
| **`L6`** | **38.95%** | **5,617 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 38.64% | 721,225 cyc | x128 | 4,290 B |
| `tamp_b13_w10_e1` | 38.84% | 161,466 cyc | x28.7 | 1,312 B |
| `lz0_b13` | 35.55% | 133,845 cyc | x23.8 | 8,320 B |
| | | | | |
| **`L5`** | **43.53%** | **3,359 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 43.27% | 801,235 cyc | x239 | 1,214 B |
| `tamp_b12_w9_e1` | 42.83% | 87,610 cyc | x26.1 | 800 B |
| `lz0_b12` | 39.40% | 72,451 cyc | x21.6 | 4,224 B |
| | | | | |
| **`L4`** | **49.59%** | **2,167 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 49.21% | 233,432 cyc | x108 | 702 B |
| `tamp_b11_w9_e0` | 48.37% | 48,958 cyc | x22.6 | 776 B |
| `lz0_b11` | 44.22% | 37,219 cyc | x17.2 | 2,176 B |
| | | | | |
| **`L3`** | **58.70%** | **1,302 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 58.68% | 473,159 cyc | x363 | 446 B |
| `tamp_b11_w8_e0` | 57.19% | 48,736 cyc | x37.4 | 520 B |
| `lz0_b10` | 51.04% | 19,163 cyc | x14.7 | 1,152 B |
| | | | | |
| **`L2`** | **72.90%** | **956 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 72.15% | 41,251 cyc | x43.1 | 318 B |
| `tamp_b8_w8_e0` | 67.58% | 11,207 cyc | x11.7 | 520 B |
| `lz0_b8` | 72.51% | 5,225 cyc | x5.46 | 384 B |
| | | | | |
| **`L1`** | **81.46%** | **870 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 80.47% | 43,830 cyc | x50.4 | 254 B |
| `tamp_b7_w8_e0` | 75.48% | 8,738 cyc | x10.0 | 520 B |
| `lz0_b8` | 72.51% | 5,225 cyc | x6.01 | 384 B |

#### `FreeRTOSConfig.h` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.41%** | **3,615,853 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 726,524 cyc | x0.20 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 333,299 cyc | x0.09 | 8,480 B |
| `lz0_b14` | 32.89%* | 262,228 cyc | x0.07 | 16,512 B |
| | | | | |
| **`L8`** | **30.10%** | **693,040 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 726,524 cyc | x1.05 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 333,299 cyc | x0.48 | 8,480 B |
| `lz0_b14` | 32.89%* | 262,228 cyc | x0.38 | 16,512 B |
| | | | | |
| **`L7`** | **33.37%** | **257,936 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 37.47%* | 726,524 cyc | x2.82 | 8,386 B |
| `tamp_b14_w13_e1` | 34.61%* | 333,299 cyc | x1.29 | 8,480 B |
| `lz0_b14` | 32.89% | 262,228 cyc | x1.02 | 16,512 B |
| | | | | |
| **`L6`** | **38.95%** | **39,962 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 38.64% | 719,427 cyc | x18.0 | 4,290 B |
| `tamp_b13_w10_e1` | 38.84% | 150,981 cyc | x3.78 | 1,312 B |
| `lz0_b13` | 35.55% | 138,531 cyc | x3.47 | 8,320 B |
| | | | | |
| **`L5`** | **43.53%** | **22,713 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 43.27% | 801,339 cyc | x35.3 | 1,214 B |
| `tamp_b12_w9_e1` | 42.83% | 86,485 cyc | x3.81 | 800 B |
| `lz0_b12` | 39.40% | 76,253 cyc | x3.36 | 4,224 B |
| | | | | |
| **`L4`** | **49.59%** | **13,940 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 49.21% | 255,995 cyc | x18.4 | 702 B |
| `tamp_b11_w9_e0` | 48.37% | 51,597 cyc | x3.70 | 776 B |
| `lz0_b11` | 44.22% | 41,163 cyc | x2.95 | 2,176 B |
| | | | | |
| **`L3`** | **58.70%** | **8,097 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 58.68% | 494,197 cyc | x61.0 | 446 B |
| `tamp_b11_w8_e0` | 57.19% | 52,029 cyc | x6.43 | 520 B |
| `lz0_b10` | 51.04% | 24,326 cyc | x3.00 | 1,152 B |
| | | | | |
| **`L2`** | **72.90%** | **5,672 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 72.15% | 74,000 cyc | x13.0 | 318 B |
| `tamp_b8_w8_e0` | 67.58% | 23,173 cyc | x4.09 | 520 B |
| `lz0_b8` | 72.51% | 10,702 cyc | x1.89 | 384 B |
| | | | | |
| **`L1`** | **81.46%** | **5,086 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 80.47% | 79,502 cyc | x15.6 | 254 B |
| `tamp_b8_w8_e0` | 67.58% | 23,173 cyc | x4.56 | 520 B |
| `lz0_b8` | 72.51% | 10,702 cyc | x2.10 | 384 B |

</details>

<details>
<summary><strong><code>ch32v003_bootloader.bin</code></strong> (1,920 B)</summary>

![ch32v003_bootloader.bin — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_ch32v003_bootloader.bin.png)

#### `ch32v003_bootloader.bin` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **91.56%** | **2,267 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l4` | 90.99% | 185,864 cyc | x82.0 | 702 B |
| `tamp_b9_w8_e0` | 91.51% | 22,987 cyc | x10.1 | 520 B |
| `lz0_b9` | 88.85% | 8,061 cyc | x3.56 | 640 B |
| | | | | |
| **`L8`** | **92.40%** | **1,103 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 92.08% | 176,291 cyc | x160 | 446 B |
| `tamp_b9_w8_e0` | 91.51% | 22,987 cyc | x20.8 | 520 B |
| `lz0_b8` | 91.72% | 3,865 cyc | x3.50 | 384 B |
| | | | | |
| **`L7`** | **94.32%** | **945 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 94.27% | 177,981 cyc | x188 | 318 B |
| `tamp_b9_w8_e0` | 91.51% | 22,987 cyc | x24.3 | 520 B |
| `lz0_b8` | 91.72% | 3,865 cyc | x4.09 | 384 B |
| | | | | |
| **`L6`** | **99.53%** | **276 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 25,473 cyc | x92.4 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 13,140 cyc | x47.6 | 520 B |
| `lz0_b7` | 97.08% | 1,941 cyc | x7.04 | 256 B |
| | | | | |
| **`L5`** | **101.82%** | **242 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 25,473 cyc | x105 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 13,140 cyc | x54.3 | 520 B |
| `lz0_b6` | 101.51% | 1,032 cyc | x4.26 | 192 B |
| | | | | |
| **`L4`** | **103.49%** | **226 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 103.39% | 25,992 cyc | x115 | 222 B |
| `tamp_b7_w8_e0` | 102.55% | 8,413 cyc | x37.3 | 520 B |
| `lz0_b6` | 101.51% | 1,032 cyc | x4.57 | 192 B |
| | | | | |
| **`L3`** | **105.21%** | **214 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 105.21% | 52,702 cyc | x246 | 206 B |
| `tamp_b7_w8_e0` | 102.55% | 8,413 cyc | x39.3 | 520 B |
| `lz0_b6` | 101.51% | 1,032 cyc | x4.82 | 192 B |
| | | | | |
| **`L2`** | **107.60%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 107.40% | 13,918 cyc | x66.4 | 206 B |
| `tamp_b7_w8_e0` | 102.55% | 8,413 cyc | x40.2 | 520 B |
| `lz0_b6` | 101.51% | 1,032 cyc | x4.93 | 192 B |
| | | | | |
| **`L1`** | **115.68%** | **200 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 113.70% | 4,368 cyc | x21.8 | 206 B |
| `tamp_b5_w8_e0` | 115.47% | 4,962 cyc | x24.8 | 520 B |
| `lz0_b5` | 109.22% | 612 cyc | x3.06 | 160 B |

#### `ch32v003_bootloader.bin` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **91.56%** | **4,365 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l4` | 90.99% | 174,042 cyc | x39.9 | 702 B |
| `tamp_b9_w8_e0` | 91.51% | 17,008 cyc | x3.90 | 520 B |
| `lz0_b9` | 88.85% | 8,596 cyc | x1.97 | 640 B |
| | | | | |
| **`L8`** | **92.40%** | **2,793 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 92.08% | 164,913 cyc | x59.0 | 446 B |
| `tamp_b9_w8_e0` | 91.51% | 17,008 cyc | x6.09 | 520 B |
| `lz0_b8` | 91.72% | 4,507 cyc | x1.61 | 384 B |
| | | | | |
| **`L7`** | **94.32%** | **2,256 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 94.27% | 166,950 cyc | x74.0 | 318 B |
| `tamp_b9_w8_e0` | 91.51% | 17,008 cyc | x7.54 | 520 B |
| `lz0_b8` | 91.72% | 4,507 cyc | x2.00 | 384 B |
| | | | | |
| **`L6`** | **99.53%** | **712 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 27,892 cyc | x39.2 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 11,455 cyc | x16.1 | 520 B |
| `lz0_b7` | 97.08% | 2,555 cyc | x3.59 | 256 B |
| | | | | |
| **`L5`** | **101.82%** | **540 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 27,892 cyc | x51.7 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 11,455 cyc | x21.2 | 520 B |
| `lz0_b6` | 101.51% | 1,629 cyc | x3.02 | 192 B |
| | | | | |
| **`L4`** | **103.49%** | **469 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 103.39% | 28,633 cyc | x61.1 | 222 B |
| `tamp_b7_w8_e0` | 102.55% | 8,961 cyc | x19.1 | 520 B |
| `lz0_b6` | 101.51% | 1,629 cyc | x3.47 | 192 B |
| | | | | |
| **`L3`** | **105.21%** | **428 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 105.21% | 51,401 cyc | x120 | 206 B |
| `tamp_b7_w8_e0` | 102.55% | 8,961 cyc | x20.9 | 520 B |
| `lz0_b6` | 101.51% | 1,629 cyc | x3.81 | 192 B |
| | | | | |
| **`L2`** | **107.60%** | **416 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 107.40% | 18,446 cyc | x44.4 | 206 B |
| `tamp_b7_w8_e0` | 102.55% | 8,961 cyc | x21.6 | 520 B |
| `lz0_b6` | 101.51% | 1,629 cyc | x3.92 | 192 B |
| | | | | |
| **`L1`** | **115.68%** | **405 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 113.70% | 9,814 cyc | x24.3 | 206 B |
| `tamp_b6_w8_e0` | 107.81% | 8,155 cyc | x20.2 | 520 B |
| `lz0_b5` | 109.22% | 1,196 cyc | x2.96 | 160 B |

#### `ch32v003_bootloader.bin` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **91.56%** | **15,593 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l4` | 90.99% | 189,049 cyc | x12.1 | 702 B |
| `tamp_b9_w8_e0` | 91.51% | 28,421 cyc | x1.82 | 520 B |
| `lz0_b9` | 88.85% | 13,424 cyc | x0.86 | 640 B |
| | | | | |
| **`L8`** | **92.40%** | **11,263 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 92.08% | 179,230 cyc | x15.9 | 446 B |
| `tamp_b9_w8_e0` | 91.51% | 28,421 cyc | x2.52 | 520 B |
| `lz0_b8` | 91.72% | 9,182 cyc | x0.82 | 384 B |
| | | | | |
| **`L7`** | **94.32%** | **9,231 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 94.27% | 181,656 cyc | x19.7 | 318 B |
| `tamp_b9_w8_e0` | 91.51% | 28,421 cyc | x3.08 | 520 B |
| `lz0_b8` | 91.72% | 9,182 cyc | x0.99 | 384 B |
| | | | | |
| **`L6`** | **99.53%** | **3,302 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 69,326 cyc | x21.0 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x7.49 | 520 B |
| `lz0_b7` | 97.08% | 6,930 cyc | x2.10 | 256 B |
| | | | | |
| **`L5`** | **101.82%** | **2,595 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 98.85% | 69,326 cyc | x26.7 | 254 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x9.53 | 520 B |
| `lz0_b6` | 101.51% | 6,006 cyc | x2.31 | 192 B |
| | | | | |
| **`L4`** | **103.49%** | **2,299 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 103.39% | 71,176 cyc | x31.0 | 222 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x10.8 | 520 B |
| `lz0_b6` | 101.51% | 6,006 cyc | x2.61 | 192 B |
| | | | | |
| **`L3`** | **105.21%** | **2,123 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 105.21% | 94,834 cyc | x44.7 | 206 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x11.7 | 520 B |
| `lz0_b6` | 101.51% | 6,006 cyc | x2.83 | 192 B |
| | | | | |
| **`L2`** | **107.60%** | **2,084 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 107.40% | 61,502 cyc | x29.5 | 206 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x11.9 | 520 B |
| `lz0_b6` | 101.51% | 6,006 cyc | x2.88 | 192 B |
| | | | | |
| **`L1`** | **115.68%** | **2,033 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 113.70% | 54,909 cyc | x27.0 | 206 B |
| `tamp_b8_w8_e0` | 95.36% | 24,735 cyc | x12.2 | 520 B |
| `lz0_b5` | 109.22% | 5,767 cyc | x2.84 | 160 B |

</details>

<details>
<summary><strong><code>ch32v30x_blink.bin</code></strong> (1,064 B)</summary>

![ch32v30x_blink.bin — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_ch32v30x_blink.bin.png)

#### `ch32v30x_blink.bin` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **64.66%** | **2,766 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w7_l6` | 64.66% | 55,991 cyc | x20.2 | 318 B |
| `tamp_b10_w8_e0` | 63.91% | 37,042 cyc | x13.4 | 520 B |
| `lz0_b8` | 62.69% | 3,008 cyc | x1.09 | 384 B |
| | | | | |
| **`L8`** | **65.79%** | **2,961 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w6_l4` | 65.70% | 58,036 cyc | x19.6 | 254 B |
| `tamp_b9_w8_e0` | 65.23% | 21,327 cyc | x7.20 | 520 B |
| `lz0_b7` | 65.60% | 1,631 cyc | x0.55 | 256 B |
| | | | | |
| **`L7`** | **67.20%** | **1,057 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 67.01% | 33,559 cyc | x31.7 | 222 B |
| `tamp_b9_w8_e0` | 65.23% | 21,327 cyc | x20.2 | 520 B |
| `lz0_b7` | 65.60% | 1,631 cyc | x1.54 | 256 B |
| | | | | |
| **`L6`** | **71.05%** | **741 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 69.27% | 9,834 cyc | x13.3 | 222 B |
| `tamp_b8_w8_e0` | 68.14% | 12,441 cyc | x16.8 | 520 B |
| `lz0_b6` | 69.74% | 910 cyc | x1.23 | 192 B |
| | | | | |
| **`L5`** | **71.71%** | **468 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 71.15% | 62,616 cyc | x134 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 12,441 cyc | x26.6 | 520 B |
| `lz0_b6` | 69.74% | 910 cyc | x1.95 | 192 B |
| | | | | |
| **`L4`** | **72.46%** | **459 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 72.09% | 36,017 cyc | x78.4 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,056 cyc | x17.5 | 520 B |
| `lz0_b6` | 69.74% | 910 cyc | x1.98 | 192 B |
| | | | | |
| **`L3`** | **74.53%** | **376 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 10,248 cyc | x27.3 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,056 cyc | x21.5 | 520 B |
| `lz0_b6` | 69.74% | 910 cyc | x2.42 | 192 B |
| | | | | |
| **`L2`** | **75.56%** | **371 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 10,248 cyc | x27.6 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,056 cyc | x21.7 | 520 B |
| `lz0_b6` | 69.74% | 910 cyc | x2.45 | 192 B |
| | | | | |
| **`L1`** | **83.46%** | **331 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 82.71% | 3,493 cyc | x10.6 | 206 B |
| `tamp_b6_w8_e0` | 77.44% | 5,875 cyc | x17.8 | 520 B |
| `lz0_b5` | 80.45% | 586 cyc | x1.77 | 160 B |

#### `ch32v30x_blink.bin` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **64.66%** | **4,075 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w7_l6` | 64.66% | 50,234 cyc | x12.3 | 318 B |
| `tamp_b10_w8_e0` | 63.91% | 22,585 cyc | x5.54 | 520 B |
| `lz0_b8` | 62.69% | 3,598 cyc | x0.88 | 384 B |
| | | | | |
| **`L8`** | **65.79%** | **4,466 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w6_l4` | 65.70% | 52,457 cyc | x11.7 | 254 B |
| `tamp_b9_w8_e0` | 65.23% | 14,594 cyc | x3.27 | 520 B |
| `lz0_b7` | 65.60% | 2,173 cyc | x0.49 | 256 B |
| | | | | |
| **`L7`** | **67.20%** | **4,380 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 67.01% | 33,007 cyc | x7.54 | 222 B |
| `tamp_b9_w8_e0` | 65.23% | 14,594 cyc | x3.33 | 520 B |
| `lz0_b7` | 65.60% | 2,173 cyc | x0.50 | 256 B |
| | | | | |
| **`L6`** | **71.05%** | **3,464 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 69.27% | 12,969 cyc | x3.74 | 222 B |
| `tamp_b8_w8_e0` | 68.14% | 10,148 cyc | x2.93 | 520 B |
| `lz0_b6` | 69.74% | 1,424 cyc | x0.41 | 192 B |
| | | | | |
| **`L5`** | **71.71%** | **1,519 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 71.15% | 57,623 cyc | x37.9 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 10,148 cyc | x6.68 | 520 B |
| `lz0_b6` | 69.74% | 1,424 cyc | x0.94 | 192 B |
| | | | | |
| **`L4`** | **72.46%** | **1,475 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 72.09% | 35,808 cyc | x24.3 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,120 cyc | x5.50 | 520 B |
| `lz0_b6` | 69.74% | 1,424 cyc | x0.97 | 192 B |
| | | | | |
| **`L3`** | **74.53%** | **1,162 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 13,617 cyc | x11.7 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,120 cyc | x6.99 | 520 B |
| `lz0_b6` | 69.74% | 1,424 cyc | x1.23 | 192 B |
| | | | | |
| **`L2`** | **75.56%** | **1,155 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 13,617 cyc | x11.8 | 206 B |
| `tamp_b7_w8_e0` | 71.90% | 8,120 cyc | x7.03 | 520 B |
| `lz0_b6` | 69.74% | 1,424 cyc | x1.23 | 192 B |
| | | | | |
| **`L1`** | **83.46%** | **963 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 82.71% | 7,622 cyc | x7.91 | 206 B |
| `tamp_b6_w8_e0` | 77.44% | 7,507 cyc | x7.79 | 520 B |
| `lz0_b5` | 80.45% | 1,156 cyc | x1.20 | 160 B |

#### `ch32v30x_blink.bin` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **64.66%** | **13,440 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w7_l6` | 64.66% | 59,507 cyc | x4.43 | 318 B |
| `tamp_b12_w8_e0` | 63.25% | 23,981 cyc | x1.78 | 520 B |
| `lz0_b8` | 62.69% | 7,396 cyc | x0.55 | 384 B |
| | | | | |
| **`L8`** | **65.79%** | **15,471 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w6_l4` | 65.70% | 62,324 cyc | x4.03 | 254 B |
| `tamp_b9_w8_e0` | 65.23% | 20,441 cyc | x1.32 | 520 B |
| `lz0_b7` | 65.60% | 6,099 cyc | x0.39 | 256 B |
| | | | | |
| **`L7`** | **67.20%** | **27,589 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 67.01% | 50,099 cyc | x1.82 | 222 B |
| `tamp_b9_w8_e0` | 65.23% | 20,441 cyc | x0.74 | 520 B |
| `lz0_b7` | 65.60% | 6,099 cyc | x0.22 | 256 B |
| | | | | |
| **`L6`** | **71.05%** | **23,460 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 69.27% | 40,626 cyc | x1.73 | 222 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x0.86 | 520 B |
| `lz0_b6` | 69.74% | 5,511 cyc | x0.23 | 192 B |
| | | | | |
| **`L5`** | **71.71%** | **9,526 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 71.15% | 68,626 cyc | x7.20 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x2.12 | 520 B |
| `lz0_b6` | 69.74% | 5,511 cyc | x0.58 | 192 B |
| | | | | |
| **`L4`** | **72.46%** | **9,203 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w4_l3` | 72.09% | 54,868 cyc | x5.96 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x2.20 | 520 B |
| `lz0_b6` | 69.74% | 5,511 cyc | x0.60 | 192 B |
| | | | | |
| **`L3`** | **74.53%** | **7,203 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 43,667 cyc | x6.06 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x2.81 | 520 B |
| `lz0_b6` | 69.74% | 5,511 cyc | x0.77 | 192 B |
| | | | | |
| **`L2`** | **75.56%** | **7,171 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 74.25% | 43,667 cyc | x6.09 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x2.82 | 520 B |
| `lz0_b6` | 69.74% | 5,511 cyc | x0.77 | 192 B |
| | | | | |
| **`L1`** | **83.46%** | **5,693 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 77.07% | 41,336 cyc | x7.26 | 206 B |
| `tamp_b8_w8_e0` | 68.14% | 20,206 cyc | x3.55 | 520 B |
| `lz0_b5` | 80.45% | 5,646 cyc | x0.99 | 160 B |

</details>

<details>
<summary><strong><code>cp.html</code></strong> (24,603 B)</summary>

![cp.html — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_cp.html.png)

#### `cp.html` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **37.40%** | **74,180 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 871,932 cyc | x11.8 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 619,371 cyc | x8.35 | 8,480 B |
| `lz0_b14` | 40.36%* | 262,839 cyc | x3.54 | 16,512 B |
| | | | | |
| **`L8`** | **38.12%** | **9,231 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 871,932 cyc | x94.5 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 619,371 cyc | x67.1 | 8,480 B |
| `lz0_b14` | 40.36%* | 262,839 cyc | x28.5 | 16,512 B |
| | | | | |
| **`L7`** | **42.02%** | **3,977 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 871,932 cyc | x219 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32% | 619,371 cyc | x156 | 8,480 B |
| `lz0_b14` | 40.36% | 262,839 cyc | x66.1 | 16,512 B |
| | | | | |
| **`L6`** | **47.98%** | **888 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 47.02% | 859,615 cyc | x968 | 4,290 B |
| `tamp_b14_w10_e0` | 47.66% | 518,834 cyc | x584 | 1,288 B |
| `lz0_b12` | 47.54% | 81,098 cyc | x91.3 | 4,224 B |
| | | | | |
| **`L5`** | **51.55%** | **663 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 51.21% | 928,127 cyc | x1,401 | 1,214 B |
| `tamp_b13_w9_e0` | 51.48% | 310,233 cyc | x468 | 776 B |
| `lz0_b12` | 47.54% | 81,098 cyc | x122 | 4,224 B |
| | | | | |
| **`L4`** | **56.31%** | **522 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 55.92% | 300,806 cyc | x577 | 702 B |
| `tamp_b12_w8_e1` | 55.86% | 171,406 cyc | x329 | 544 B |
| `lz0_b11` | 52.68% | 40,329 cyc | x77.3 | 2,176 B |
| | | | | |
| **`L3`** | **64.02%** | **407 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 60.17% | 295,558 cyc | x727 | 446 B |
| `tamp_b10_w8_e0` | 60.52% | 43,209 cyc | x106 | 520 B |
| `lz0_b10` | 59.27% | 19,752 cyc | x48.6 | 1,152 B |
| | | | | |
| **`L2`** | **74.18%** | **354 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 70.34% | 44,418 cyc | x126 | 446 B |
| `tamp_b8_w8_e0` | 72.97% | 13,683 cyc | x38.7 | 520 B |
| `lz0_b9` | 67.62% | 9,442 cyc | x26.7 | 640 B |
| | | | | |
| **`L1`** | **82.68%** | **305 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 80.69% | 46,603 cyc | x153 | 318 B |
| `tamp_b8_w8_e0` | 72.97% | 13,683 cyc | x44.9 | 520 B |
| `lz0_b8` | 79.40% | 4,526 cyc | x14.9 | 384 B |

#### `cp.html` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **37.40%** | **353,848 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 767,906 cyc | x2.17 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 370,038 cyc | x1.05 | 8,480 B |
| `lz0_b14` | 40.36%* | 266,055 cyc | x0.75 | 16,512 B |
| | | | | |
| **`L8`** | **38.12%** | **60,714 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 767,906 cyc | x12.6 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 370,038 cyc | x6.09 | 8,480 B |
| `lz0_b14` | 40.36%* | 266,055 cyc | x4.38 | 16,512 B |
| | | | | |
| **`L7`** | **42.02%** | **23,053 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 767,906 cyc | x33.3 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32% | 370,038 cyc | x16.1 | 8,480 B |
| `lz0_b14` | 40.36% | 266,055 cyc | x11.5 | 16,512 B |
| | | | | |
| **`L6`** | **47.98%** | **3,879 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 47.02% | 756,064 cyc | x195 | 4,290 B |
| `tamp_b14_w10_e0` | 47.66% | 298,996 cyc | x77.1 | 1,288 B |
| `lz0_b12` | 47.54% | 81,964 cyc | x21.1 | 4,224 B |
| | | | | |
| **`L5`** | **51.55%** | **2,557 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 51.21% | 835,401 cyc | x327 | 1,214 B |
| `tamp_b13_w9_e0` | 51.48% | 180,097 cyc | x70.4 | 776 B |
| `lz0_b12` | 47.54% | 81,964 cyc | x32.1 | 4,224 B |
| | | | | |
| **`L4`** | **56.31%** | **1,837 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 55.92% | 262,022 cyc | x143 | 702 B |
| `tamp_b12_w8_e1` | 55.86% | 98,463 cyc | x53.6 | 544 B |
| `lz0_b11` | 52.68% | 41,129 cyc | x22.4 | 2,176 B |
| | | | | |
| **`L3`** | **64.02%** | **1,273 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 60.17% | 257,533 cyc | x202 | 446 B |
| `tamp_b10_w8_e0` | 60.52% | 27,588 cyc | x21.7 | 520 B |
| `lz0_b10` | 59.27% | 20,491 cyc | x16.1 | 1,152 B |
| | | | | |
| **`L2`** | **74.18%** | **962 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 70.34% | 43,542 cyc | x45.3 | 446 B |
| `tamp_b8_w8_e0` | 72.97% | 11,630 cyc | x12.1 | 520 B |
| `lz0_b9` | 67.62% | 10,089 cyc | x10.5 | 640 B |
| | | | | |
| **`L1`** | **82.68%** | **886 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 80.69% | 45,963 cyc | x51.9 | 318 B |
| `tamp_b8_w8_e0` | 72.97% | 11,630 cyc | x13.1 | 520 B |
| `lz0_b8` | 79.40% | 5,128 cyc | x5.79 | 384 B |

#### `cp.html` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **37.40%** | **2,281,175 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 747,762 cyc | x0.33 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 332,956 cyc | x0.15 | 8,480 B |
| `lz0_b14` | 40.36%* | 266,699 cyc | x0.12 | 16,512 B |
| | | | | |
| **`L8`** | **38.12%** | **409,362 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 747,762 cyc | x1.83 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32%* | 332,956 cyc | x0.81 | 8,480 B |
| `lz0_b14` | 40.36%* | 266,699 cyc | x0.65 | 16,512 B |
| | | | | |
| **`L7`** | **42.02%** | **163,081 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 45.39%* | 747,762 cyc | x4.59 | 8,386 B |
| `tamp_b14_w13_e1` | 41.32% | 332,956 cyc | x2.04 | 8,480 B |
| `lz0_b14` | 40.36% | 266,699 cyc | x1.64 | 16,512 B |
| | | | | |
| **`L6`** | **47.98%** | **27,247 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l6` | 47.02% | 735,558 cyc | x27.0 | 4,290 B |
| `tamp_b14_w10_e0` | 47.66% | 264,096 cyc | x9.69 | 1,288 B |
| `lz0_b12` | 47.54% | 87,109 cyc | x3.20 | 4,224 B |
| | | | | |
| **`L5`** | **51.55%** | **17,390 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 51.21% | 812,708 cyc | x46.7 | 1,214 B |
| `tamp_b13_w9_e0` | 51.48% | 170,697 cyc | x9.82 | 776 B |
| `lz0_b12` | 47.54% | 87,109 cyc | x5.01 | 4,224 B |
| | | | | |
| **`L4`** | **56.31%** | **12,163 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 55.92% | 290,670 cyc | x23.9 | 702 B |
| `tamp_b12_w8_e1` | 55.86% | 100,123 cyc | x8.23 | 544 B |
| `lz0_b11` | 52.68% | 47,231 cyc | x3.88 | 2,176 B |
| | | | | |
| **`L3`** | **64.02%** | **8,137 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 60.17% | 286,198 cyc | x35.2 | 446 B |
| `tamp_b10_w8_e0` | 60.52% | 35,447 cyc | x4.36 | 520 B |
| `lz0_b10` | 59.27% | 26,218 cyc | x3.22 | 1,152 B |
| | | | | |
| **`L2`** | **74.18%** | **5,882 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 70.34% | 75,932 cyc | x12.9 | 446 B |
| `tamp_b8_w8_e0` | 72.97% | 23,887 cyc | x4.06 | 520 B |
| `lz0_b9` | 67.62% | 15,860 cyc | x2.70 | 640 B |
| | | | | |
| **`L1`** | **82.68%** | **5,445 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 80.69% | 82,188 cyc | x15.1 | 318 B |
| `tamp_b8_w8_e0` | 72.97% | 23,887 cyc | x4.39 | 520 B |
| `lz0_b8` | 79.40% | 10,385 cyc | x1.91 | 384 B |

</details>

<details>
<summary><strong><code>cp.html.gz</code></strong> (7,960 B)</summary>

![cp.html.gz — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_cp.html.gz.png)

#### `cp.html.gz` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **103.73%** | **1,706 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x496 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x205 | 4,360 B |
| `lz0_b8` | 102.09% | 1,884 cyc | x1.10 | 384 B |
| | | | | |
| **`L8`** | **104.43%** | **286 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x2,959 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,222 | 4,360 B |
| `lz0_b7` | 104.01% | 1,148 cyc | x4.01 | 256 B |
| | | | | |
| **`L7`** | **104.48%** | **279 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x3,034 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,253 | 4,360 B |
| `lz0_b7` | 104.01% | 1,148 cyc | x4.11 | 256 B |
| | | | | |
| **`L6`** | **106.58%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x4,028 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,663 | 4,360 B |
| `lz0_b6` | 106.37% | 715 cyc | x3.40 | 192 B |
| | | | | |
| **`L5`** | **106.58%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x4,028 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,663 | 4,360 B |
| `lz0_b6` | 106.37% | 715 cyc | x3.40 | 192 B |
| | | | | |
| **`L4`** | **106.58%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x4,028 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,663 | 4,360 B |
| `lz0_b6` | 106.37% | 715 cyc | x3.40 | 192 B |
| | | | | |
| **`L3`** | **106.58%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x4,028 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,663 | 4,360 B |
| `lz0_b6` | 106.37% | 715 cyc | x3.40 | 192 B |
| | | | | |
| **`L2`** | **106.58%** | **210 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 846,798 cyc | x4,028 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 349,673 cyc | x1,663 | 4,360 B |
| `lz0_b6` | 106.37% | 715 cyc | x3.40 | 192 B |
| | | | | |
| **`L1`** | **114.72%** | **195 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 114.13% | 14,782 cyc | x75.8 | 206 B |
| `tamp_b7_w8_e0` | 114.67% | 8,555 cyc | x43.9 | 520 B |
| `lz0_b5` | 112.55% | 521 cyc | x2.67 | 160 B |

#### `cp.html.gz` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **103.73%** | **1,914 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x415 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x133 | 4,360 B |
| `lz0_b8` | 102.09% | 2,232 cyc | x1.17 | 384 B |
| | | | | |
| **`L8`** | **104.43%** | **495 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,605 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x514 | 4,360 B |
| `lz0_b7` | 104.01% | 1,527 cyc | x3.08 | 256 B |
| | | | | |
| **`L7`** | **104.48%** | **479 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,658 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x530 | 4,360 B |
| `lz0_b7` | 104.01% | 1,527 cyc | x3.19 | 256 B |
| | | | | |
| **`L6`** | **106.58%** | **408 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,946 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x623 | 4,360 B |
| `lz0_b6` | 106.37% | 1,124 cyc | x2.75 | 192 B |
| | | | | |
| **`L5`** | **106.58%** | **408 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,946 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x623 | 4,360 B |
| `lz0_b6` | 106.37% | 1,124 cyc | x2.75 | 192 B |
| | | | | |
| **`L4`** | **106.58%** | **408 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,946 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x623 | 4,360 B |
| `lz0_b6` | 106.37% | 1,124 cyc | x2.75 | 192 B |
| | | | | |
| **`L3`** | **106.58%** | **408 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,946 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x623 | 4,360 B |
| `lz0_b6` | 106.37% | 1,124 cyc | x2.75 | 192 B |
| | | | | |
| **`L2`** | **106.58%** | **408 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 794,819 cyc | x1,946 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 254,301 cyc | x623 | 4,360 B |
| `lz0_b6` | 106.37% | 1,124 cyc | x2.75 | 192 B |
| | | | | |
| **`L1`** | **114.72%** | **393 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 114.13% | 19,238 cyc | x49.0 | 206 B |
| `tamp_b7_w8_e0` | 114.67% | 8,973 cyc | x22.8 | 520 B |
| `lz0_b5` | 112.55% | 1,016 cyc | x2.59 | 160 B |

#### `cp.html.gz` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **103.73%** | **3,596 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x236 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x71.0 | 4,360 B |
| `lz0_b8` | 102.09% | 5,134 cyc | x1.43 | 384 B |
| | | | | |
| **`L8`** | **104.43%** | **2,135 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x397 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x120 | 4,360 B |
| `lz0_b7` | 104.01% | 4,653 cyc | x2.18 | 256 B |
| | | | | |
| **`L7`** | **104.48%** | **2,071 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x410 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x123 | 4,360 B |
| `lz0_b7` | 104.01% | 4,653 cyc | x2.25 | 256 B |
| | | | | |
| **`L6`** | **106.58%** | **2,004 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x424 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x127 | 4,360 B |
| `lz0_b6` | 106.37% | 4,534 cyc | x2.26 | 192 B |
| | | | | |
| **`L5`** | **106.58%** | **2,004 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x424 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x127 | 4,360 B |
| `lz0_b6` | 106.37% | 4,534 cyc | x2.26 | 192 B |
| | | | | |
| **`L4`** | **106.58%** | **2,004 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x424 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x127 | 4,360 B |
| `lz0_b6` | 106.37% | 4,534 cyc | x2.26 | 192 B |
| | | | | |
| **`L3`** | **106.58%** | **2,004 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x424 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x127 | 4,360 B |
| `lz0_b6` | 106.37% | 4,534 cyc | x2.26 | 192 B |
| | | | | |
| **`L2`** | **106.58%** | **2,004 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 112.07%* | 848,723 cyc | x424 | 1,214 B |
| `tamp_b14_w12_e0` | 110.20%* | 255,360 cyc | x127 | 4,360 B |
| `lz0_b6` | 106.37% | 4,534 cyc | x2.26 | 192 B |
| | | | | |
| **`L1`** | **114.72%** | **1,989 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 114.13% | 63,669 cyc | x32.0 | 206 B |
| `tamp_b8_w8_e0` | 113.54% | 25,345 cyc | x12.7 | 520 B |
| `lz0_b5` | 112.55% | 5,037 cyc | x2.53 | 160 B |

</details>

<details>
<summary><strong><code>data-package.json</code></strong> (4,320 B)</summary>

![data-package.json — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_data-package.json.png)

#### `data-package.json` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **22.59%** | **10,192 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 195,536 cyc | x19.2 | 2,238 B |
| `tamp_b14_w11_e1` | 21.99% | 174,505 cyc | x17.1 | 2,336 B |
| `lz0_b12` | 22.29% | 46,673 cyc | x4.58 | 4,224 B |
| | | | | |
| **`L8`** | **23.43%** | **5,922 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 195,536 cyc | x33.0 | 2,238 B |
| `tamp_b14_w9_e1` | 23.33% | 158,863 cyc | x26.8 | 800 B |
| `lz0_b12` | 22.29% | 46,673 cyc | x7.88 | 4,224 B |
| | | | | |
| **`L7`** | **25.05%** | **3,084 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l6` | 24.68% | 194,015 cyc | x62.9 | 702 B |
| `tamp_b14_w9_e1` | 23.33% | 158,863 cyc | x51.5 | 800 B |
| `lz0_b12` | 22.29% | 46,673 cyc | x15.1 | 4,224 B |
| | | | | |
| **`L6`** | **28.96%** | **1,023 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 176,915 cyc | x173 | 446 B |
| `tamp_b12_w8_e1` | 27.73% | 143,376 cyc | x140 | 544 B |
| `lz0_b11` | 25.44% | 24,635 cyc | x24.1 | 2,176 B |
| | | | | |
| **`L5`** | **31.00%** | **761 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 176,915 cyc | x232 | 446 B |
| `tamp_b14_w8_e0` | 29.86% | 150,788 cyc | x198 | 520 B |
| `lz0_b10` | 30.74% | 13,130 cyc | x17.3 | 1,152 B |
| | | | | |
| **`L4`** | **33.73%** | **665 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 176,915 cyc | x266 | 446 B |
| `tamp_b11_w8_e0` | 32.50% | 70,300 cyc | x106 | 520 B |
| `lz0_b10` | 30.74% | 13,130 cyc | x19.8 | 1,152 B |
| | | | | |
| **`L3`** | **38.43%** | **463 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l6` | 33.96% | 52,764 cyc | x114 | 446 B |
| `tamp_b10_w8_e0` | 35.16% | 37,682 cyc | x81.4 | 520 B |
| `lz0_b9` | 37.71% | 7,078 cyc | x15.3 | 640 B |
| | | | | |
| **`L2`** | **53.70%** | **391 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 52.92% | 18,904 cyc | x48.4 | 318 B |
| `tamp_b8_w8_e0` | 48.15% | 12,976 cyc | x33.2 | 520 B |
| `lz0_b8` | 49.91% | 4,041 cyc | x10.3 | 384 B |
| | | | | |
| **`L1`** | **61.62%** | **321 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w6_l4` | 61.20% | 69,568 cyc | x217 | 254 B |
| `tamp_b8_w8_e0` | 48.15% | 12,976 cyc | x40.4 | 520 B |
| `lz0_b8` | 49.91% | 4,041 cyc | x12.6 | 384 B |

#### `data-package.json` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **22.59%** | **53,757 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 156,946 cyc | x2.92 | 2,238 B |
| `tamp_b14_w11_e1` | 21.99% | 91,816 cyc | x1.71 | 2,336 B |
| `lz0_b12` | 22.29% | 47,137 cyc | x0.88 | 4,224 B |
| | | | | |
| **`L8`** | **23.43%** | **38,953 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 156,946 cyc | x4.03 | 2,238 B |
| `tamp_b14_w9_e1` | 23.33% | 76,821 cyc | x1.97 | 800 B |
| `lz0_b12` | 22.29% | 47,137 cyc | x1.21 | 4,224 B |
| | | | | |
| **`L7`** | **25.05%** | **17,345 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l6` | 24.68% | 155,741 cyc | x8.98 | 702 B |
| `tamp_b14_w9_e1` | 23.33% | 76,821 cyc | x4.43 | 800 B |
| `lz0_b12` | 22.29% | 47,137 cyc | x2.72 | 4,224 B |
| | | | | |
| **`L6`** | **28.96%** | **5,569 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 143,979 cyc | x25.9 | 446 B |
| `tamp_b12_w8_e1` | 27.73% | 70,204 cyc | x12.6 | 544 B |
| `lz0_b11` | 25.44% | 25,102 cyc | x4.51 | 2,176 B |
| | | | | |
| **`L5`** | **31.00%** | **3,561 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 143,979 cyc | x40.4 | 446 B |
| `tamp_b14_w8_e0` | 29.86% | 74,886 cyc | x21.0 | 520 B |
| `lz0_b10` | 30.74% | 13,677 cyc | x3.84 | 1,152 B |
| | | | | |
| **`L4`** | **33.73%** | **2,795 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 28.73% | 143,979 cyc | x51.5 | 446 B |
| `tamp_b11_w8_e0` | 32.50% | 36,958 cyc | x13.2 | 520 B |
| `lz0_b10` | 30.74% | 13,677 cyc | x4.89 | 1,152 B |
| | | | | |
| **`L3`** | **38.43%** | **1,431 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l6` | 33.96% | 46,844 cyc | x32.7 | 446 B |
| `tamp_b10_w8_e0` | 35.16% | 22,066 cyc | x15.4 | 520 B |
| `lz0_b9` | 37.71% | 7,675 cyc | x5.36 | 640 B |
| | | | | |
| **`L2`** | **53.70%** | **1,096 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 52.92% | 19,811 cyc | x18.1 | 318 B |
| `tamp_b8_w8_e0` | 48.15% | 10,315 cyc | x9.41 | 520 B |
| `lz0_b8` | 49.91% | 4,654 cyc | x4.25 | 384 B |
| | | | | |
| **`L1`** | **61.62%** | **870 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w6_l4` | 61.20% | 64,868 cyc | x74.6 | 254 B |
| `tamp_b8_w8_e0` | 48.15% | 10,315 cyc | x11.9 | 520 B |
| `lz0_b8` | 49.91% | 4,654 cyc | x5.35 | 384 B |

#### `data-package.json` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **22.59%** | **263,267 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 158,052 cyc | x0.60 | 2,238 B |
| `tamp_b14_w11_e1` | 21.99% | 83,368 cyc | x0.32 | 2,336 B |
| `lz0_b12` | 22.29% | 50,503 cyc | x0.19 | 4,224 B |
| | | | | |
| **`L8`** | **23.43%** | **194,088 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 22.45% | 158,052 cyc | x0.81 | 2,238 B |
| `tamp_b14_w9_e1` | 23.33% | 68,603 cyc | x0.35 | 800 B |
| `lz0_b12` | 22.29% | 50,503 cyc | x0.26 | 4,224 B |
| | | | | |
| **`L7`** | **25.05%** | **112,120 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l6` | 24.68% | 157,693 cyc | x1.41 | 702 B |
| `tamp_b14_w9_e1` | 23.33% | 68,603 cyc | x0.61 | 800 B |
| `lz0_b12` | 22.29% | 50,503 cyc | x0.45 | 4,224 B |
| | | | | |
| **`L6`** | **28.96%** | **39,651 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l6` | 26.60% | 156,199 cyc | x3.94 | 446 B |
| `tamp_b14_w8_e1` | 26.04% | 67,414 cyc | x1.70 | 544 B |
| `lz0_b11` | 25.44% | 29,116 cyc | x0.73 | 2,176 B |
| | | | | |
| **`L5`** | **31.00%** | **25,063 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l6` | 26.60% | 156,199 cyc | x6.23 | 446 B |
| `tamp_b14_w8_e0` | 29.86% | 67,612 cyc | x2.70 | 520 B |
| `lz0_b10` | 30.74% | 17,757 cyc | x0.71 | 1,152 B |
| | | | | |
| **`L4`** | **33.73%** | **19,097 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l6` | 26.60% | 156,199 cyc | x8.18 | 446 B |
| `tamp_b11_w8_e0` | 32.50% | 40,357 cyc | x2.11 | 520 B |
| `lz0_b10` | 30.74% | 17,757 cyc | x0.93 | 1,152 B |
| | | | | |
| **`L3`** | **38.43%** | **8,938 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l6` | 33.96% | 63,537 cyc | x7.11 | 446 B |
| `tamp_b10_w8_e0` | 35.16% | 27,540 cyc | x3.08 | 520 B |
| `lz0_b9` | 37.71% | 11,881 cyc | x1.33 | 640 B |
| | | | | |
| **`L2`** | **53.70%** | **6,589 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 52.92% | 43,196 cyc | x6.56 | 318 B |
| `tamp_b8_w8_e0` | 48.15% | 20,130 cyc | x3.06 | 520 B |
| `lz0_b8` | 49.91% | 9,241 cyc | x1.40 | 384 B |
| | | | | |
| **`L1`** | **61.62%** | **5,171 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w6_l4` | 61.20% | 93,515 cyc | x18.1 | 254 B |
| `tamp_b8_w8_e0` | 48.15% | 20,130 cyc | x3.89 | 520 B |
| `lz0_b8` | 49.91% | 9,241 cyc | x1.79 | 384 B |

</details>

<details>
<summary><strong><code>fields.c</code></strong> (11,150 B)</summary>

![fields.c — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_fields.c.png)

#### `fields.c` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.27%** | **33,956 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 649,907 cyc | x19.1 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 470,523 cyc | x13.9 | 4,384 B |
| `lz0_b14` | 30.00% | 178,757 cyc | x5.26 | 16,512 B |
| | | | | |
| **`L8`** | **31.99%** | **9,691 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 649,907 cyc | x67.1 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 470,523 cyc | x48.6 | 4,384 B |
| `lz0_b14` | 30.00% | 178,757 cyc | x18.4 | 16,512 B |
| | | | | |
| **`L7`** | **34.50%** | **5,442 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 649,907 cyc | x119 | 8,386 B |
| `tamp_b14_w11_e1` | 34.33% | 450,897 cyc | x82.8 | 2,336 B |
| `lz0_b13` | 32.30% | 111,702 cyc | x20.5 | 8,320 B |
| | | | | |
| **`L6`** | **40.48%** | **1,254 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w10_l4` | 40.22% | 428,928 cyc | x342 | 1,214 B |
| `tamp_b12_w10_e0` | 40.22% | 151,359 cyc | x121 | 1,288 B |
| `lz0_b11` | 39.37% | 33,424 cyc | x26.7 | 2,176 B |
| | | | | |
| **`L5`** | **45.04%** | **795 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 44.48% | 450,746 cyc | x567 | 702 B |
| `tamp_b11_w9_e0` | 44.80% | 76,797 cyc | x96.6 | 776 B |
| `lz0_b11` | 39.37% | 33,424 cyc | x42.0 | 2,176 B |
| | | | | |
| **`L4`** | **51.66%** | **562 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 51.23% | 68,004 cyc | x121 | 446 B |
| `tamp_b10_w8_e0` | 49.45% | 41,126 cyc | x73.2 | 520 B |
| `lz0_b10` | 45.61% | 18,057 cyc | x32.1 | 1,152 B |
| | | | | |
| **`L3`** | **62.60%** | **373 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 59.73% | 36,497 cyc | x97.9 | 318 B |
| `tamp_b8_w8_e0` | 59.87% | 13,160 cyc | x35.3 | 520 B |
| `lz0_b9` | 53.88% | 9,345 cyc | x25.1 | 640 B |
| | | | | |
| **`L2`** | **84.35%** | **276 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w6_l4` | 79.93% | 12,281 cyc | x44.5 | 254 B |
| `tamp_b7_w8_e0` | 70.90% | 8,497 cyc | x30.8 | 520 B |
| `lz0_b7` | 75.93% | 2,437 cyc | x8.83 | 256 B |
| | | | | |
| **`L1`** | **92.85%** | **247 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.61% | 12,671 cyc | x51.4 | 222 B |
| `tamp_b6_w8_e0` | 85.22% | 6,159 cyc | x25.0 | 520 B |
| `lz0_b6` | 90.55% | 1,278 cyc | x5.18 | 192 B |

#### `fields.c` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.27%** | **166,414 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 542,392 cyc | x3.26 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 252,695 cyc | x1.52 | 4,384 B |
| `lz0_b14` | 30.00% | 178,925 cyc | x1.08 | 16,512 B |
| | | | | |
| **`L8`** | **31.99%** | **61,773 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 542,392 cyc | x8.78 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 252,695 cyc | x4.09 | 4,384 B |
| `lz0_b14` | 30.00% | 178,925 cyc | x2.90 | 16,512 B |
| | | | | |
| **`L7`** | **34.50%** | **31,259 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 542,392 cyc | x17.4 | 8,386 B |
| `tamp_b14_w11_e1` | 34.33% | 234,358 cyc | x7.50 | 2,336 B |
| `lz0_b13` | 32.30% | 111,845 cyc | x3.58 | 8,320 B |
| | | | | |
| **`L6`** | **40.48%** | **6,419 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w10_l4` | 40.22% | 365,287 cyc | x56.9 | 1,214 B |
| `tamp_b12_w10_e0` | 40.22% | 85,492 cyc | x13.3 | 1,288 B |
| `lz0_b11` | 39.37% | 34,253 cyc | x5.34 | 2,176 B |
| | | | | |
| **`L5`** | **45.04%** | **3,411 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 44.48% | 387,078 cyc | x113 | 702 B |
| `tamp_b11_w9_e0` | 44.80% | 46,698 cyc | x13.7 | 776 B |
| `lz0_b11` | 39.37% | 34,253 cyc | x10.0 | 2,176 B |
| | | | | |
| **`L4`** | **51.66%** | **2,131 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 51.23% | 62,061 cyc | x29.1 | 446 B |
| `tamp_b10_w8_e0` | 49.45% | 25,524 cyc | x12.0 | 520 B |
| `lz0_b10` | 45.61% | 18,828 cyc | x8.84 | 1,152 B |
| | | | | |
| **`L3`** | **62.60%** | **1,124 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 59.73% | 37,098 cyc | x33.0 | 318 B |
| `tamp_b8_w8_e0` | 59.87% | 10,743 cyc | x9.56 | 520 B |
| `lz0_b9` | 53.88% | 10,032 cyc | x8.93 | 640 B |
| | | | | |
| **`L2`** | **84.35%** | **649 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w6_l4` | 79.93% | 15,498 cyc | x23.9 | 254 B |
| `tamp_b7_w8_e0` | 70.90% | 8,516 cyc | x13.1 | 520 B |
| `lz0_b7` | 75.93% | 3,090 cyc | x4.76 | 256 B |
| | | | | |
| **`L1`** | **92.85%** | **593 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.61% | 16,254 cyc | x27.4 | 222 B |
| `tamp_b6_w8_e0` | 85.22% | 8,040 cyc | x13.5 | 520 B |
| `lz0_b6` | 90.55% | 1,942 cyc | x3.27 | 192 B |

#### `fields.c` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.27%** | **927,409 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 545,620 cyc | x0.59 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 229,324 cyc | x0.25 | 4,384 B |
| `lz0_b14` | 30.00% | 180,269 cyc | x0.19 | 16,512 B |
| | | | | |
| **`L8`** | **31.99%** | **360,259 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 545,620 cyc | x1.51 | 8,386 B |
| `tamp_b14_w12_e1` | 33.00%* | 229,324 cyc | x0.64 | 4,384 B |
| `lz0_b14` | 30.00% | 180,269 cyc | x0.50 | 16,512 B |
| | | | | |
| **`L7`** | **34.50%** | **194,687 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 35.08%* | 545,620 cyc | x2.80 | 8,386 B |
| `tamp_b14_w11_e1` | 34.33% | 211,079 cyc | x1.08 | 2,336 B |
| `lz0_b13` | 32.30% | 115,398 cyc | x0.59 | 8,320 B |
| | | | | |
| **`L6`** | **40.48%** | **41,157 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w10_l4` | 40.22% | 384,984 cyc | x9.35 | 1,214 B |
| `tamp_b12_w10_e0` | 40.22% | 83,093 cyc | x2.02 | 1,288 B |
| `lz0_b11` | 39.37% | 38,984 cyc | x0.95 | 2,176 B |
| | | | | |
| **`L5`** | **45.04%** | **21,305 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 44.48% | 409,384 cyc | x19.2 | 702 B |
| `tamp_b11_w9_e0` | 44.80% | 50,472 cyc | x2.37 | 776 B |
| `lz0_b11` | 39.37% | 38,984 cyc | x1.83 | 2,176 B |
| | | | | |
| **`L4`** | **51.66%** | **12,986 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 51.23% | 85,868 cyc | x6.61 | 446 B |
| `tamp_b10_w8_e0` | 49.45% | 32,219 cyc | x2.48 | 520 B |
| `lz0_b10` | 45.61% | 23,848 cyc | x1.84 | 1,152 B |
| | | | | |
| **`L3`** | **62.60%** | **6,317 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 59.73% | 64,275 cyc | x10.2 | 318 B |
| `tamp_b8_w8_e0` | 59.87% | 21,952 cyc | x3.47 | 520 B |
| `lz0_b9` | 53.88% | 15,478 cyc | x2.45 | 640 B |
| | | | | |
| **`L2`** | **84.35%** | **3,489 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w6_l4` | 79.93% | 49,591 cyc | x14.2 | 254 B |
| `tamp_b8_w8_e0` | 59.87% | 21,952 cyc | x6.29 | 520 B |
| `lz0_b7` | 75.93% | 8,480 cyc | x2.43 | 256 B |
| | | | | |
| **`L1`** | **92.85%** | **3,274 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.61% | 53,476 cyc | x16.3 | 222 B |
| `tamp_b8_w8_e0` | 59.87% | 21,952 cyc | x6.71 | 520 B |
| `lz0_b6` | 90.55% | 7,250 cyc | x2.21 | 192 B |

</details>

<details>
<summary><strong><code>fvp_base_gicv3.dtb</code></strong> (10,908 B)</summary>

![fvp_base_gicv3.dtb — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_fvp_base_gicv3.dtb.png)

#### `fvp_base_gicv3.dtb` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **28.91%** | **27,675 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 516,523 cyc | x18.7 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 430,582 cyc | x15.6 | 4,384 B |
| `lz0_b12` | 26.76% | 49,307 cyc | x1.78 | 4,224 B |
| | | | | |
| **`L8`** | **29.61%** | **9,740 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 516,523 cyc | x53.0 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 430,582 cyc | x44.2 | 4,384 B |
| `lz0_b11` | 29.06% | 25,733 cyc | x2.64 | 2,176 B |
| | | | | |
| **`L7`** | **31.70%** | **4,565 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61% | 516,523 cyc | x113 | 702 B |
| `tamp_b13_w9_e1` | 31.45% | 255,663 cyc | x56.0 | 800 B |
| `lz0_b10` | 31.37% | 13,815 cyc | x3.03 | 1,152 B |
| | | | | |
| **`L6`** | **36.22%** | **1,296 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 35.67% | 51,561 cyc | x39.8 | 446 B |
| `tamp_b11_w8_e0` | 35.08% | 69,193 cyc | x53.4 | 520 B |
| `lz0_b9` | 35.69% | 7,316 cyc | x5.64 | 640 B |
| | | | | |
| **`L5`** | **40.51%** | **929 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 39.07% | 28,782 cyc | x31.0 | 446 B |
| `tamp_b9_w8_e0` | 39.78% | 20,248 cyc | x21.8 | 520 B |
| `lz0_b9` | 35.69% | 7,316 cyc | x7.88 | 640 B |
| | | | | |
| **`L4`** | **43.36%** | **722 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 43.34% | 212,975 cyc | x295 | 318 B |
| `tamp_b9_w8_e0` | 39.78% | 20,248 cyc | x28.0 | 520 B |
| `lz0_b8` | 43.08% | 4,054 cyc | x5.61 | 384 B |
| | | | | |
| **`L3`** | **51.78%** | **466 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 50.47% | 31,152 cyc | x66.9 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 12,398 cyc | x26.6 | 520 B |
| `lz0_b8` | 43.08% | 4,054 cyc | x8.70 | 384 B |
| | | | | |
| **`L2`** | **52.04%** | **456 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 51.94% | 16,961 cyc | x37.2 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 12,398 cyc | x27.2 | 520 B |
| `lz0_b8` | 43.08% | 4,054 cyc | x8.89 | 384 B |
| | | | | |
| **`L1`** | **60.58%** | **397 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 59.64% | 18,405 cyc | x46.4 | 206 B |
| `tamp_b7_w8_e0` | 56.50% | 8,275 cyc | x20.9 | 520 B |
| `lz0_b7` | 53.84% | 2,321 cyc | x5.85 | 256 B |

#### `fvp_base_gicv3.dtb` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **28.91%** | **155,126 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 424,239 cyc | x2.73 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 227,712 cyc | x1.47 | 4,384 B |
| `lz0_b12` | 26.76% | 49,395 cyc | x0.32 | 4,224 B |
| | | | | |
| **`L8`** | **29.61%** | **74,623 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 424,239 cyc | x5.69 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 227,712 cyc | x3.05 | 4,384 B |
| `lz0_b11` | 29.06% | 26,293 cyc | x0.35 | 2,176 B |
| | | | | |
| **`L7`** | **31.70%** | **30,126 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61% | 424,239 cyc | x14.1 | 702 B |
| `tamp_b13_w9_e1` | 31.45% | 123,346 cyc | x4.09 | 800 B |
| `lz0_b10` | 31.37% | 14,221 cyc | x0.47 | 1,152 B |
| | | | | |
| **`L6`** | **36.22%** | **6,949 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 35.67% | 45,718 cyc | x6.58 | 446 B |
| `tamp_b11_w8_e0` | 35.08% | 36,781 cyc | x5.29 | 520 B |
| `lz0_b9` | 35.69% | 7,835 cyc | x1.13 | 640 B |
| | | | | |
| **`L5`** | **40.51%** | **4,358 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 39.07% | 27,607 cyc | x6.33 | 446 B |
| `tamp_b9_w8_e0` | 39.78% | 13,844 cyc | x3.18 | 520 B |
| `lz0_b9` | 35.69% | 7,835 cyc | x1.80 | 640 B |
| | | | | |
| **`L4`** | **43.36%** | **3,026 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 43.34% | 178,409 cyc | x58.9 | 318 B |
| `tamp_b9_w8_e0` | 39.78% | 13,844 cyc | x4.57 | 520 B |
| `lz0_b8` | 43.08% | 4,626 cyc | x1.53 | 384 B |
| | | | | |
| **`L3`** | **51.78%** | **1,445 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 50.47% | 30,921 cyc | x21.4 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 9,860 cyc | x6.82 | 520 B |
| `lz0_b8` | 43.08% | 4,626 cyc | x3.20 | 384 B |
| | | | | |
| **`L2`** | **52.04%** | **1,383 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 51.94% | 17,892 cyc | x12.9 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 9,860 cyc | x7.13 | 520 B |
| `lz0_b8` | 43.08% | 4,626 cyc | x3.34 | 384 B |
| | | | | |
| **`L1`** | **60.58%** | **1,246 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 59.64% | 19,815 cyc | x15.9 | 206 B |
| `tamp_b7_w8_e0` | 56.50% | 8,103 cyc | x6.50 | 520 B |
| `lz0_b7` | 53.84% | 2,982 cyc | x2.39 | 256 B |

#### `fvp_base_gicv3.dtb` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **28.91%** | **710,566 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 413,135 cyc | x0.58 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 199,837 cyc | x0.28 | 4,384 B |
| `lz0_b12` | 26.76% | 52,832 cyc | x0.07 | 4,224 B |
| | | | | |
| **`L8`** | **29.61%** | **336,503 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61%* | 413,135 cyc | x1.23 | 702 B |
| `tamp_b14_w12_e1` | 29.81%* | 199,837 cyc | x0.59 | 4,384 B |
| `lz0_b11` | 29.06% | 30,112 cyc | x0.09 | 2,176 B |
| | | | | |
| **`L7`** | **31.70%** | **175,734 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 31.61% | 413,135 cyc | x2.35 | 702 B |
| `tamp_b13_w9_e1` | 31.45% | 111,444 cyc | x0.63 | 800 B |
| `lz0_b10` | 31.37% | 18,614 cyc | x0.11 | 1,152 B |
| | | | | |
| **`L6`** | **36.22%** | **44,810 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 35.67% | 62,796 cyc | x1.40 | 446 B |
| `tamp_b11_w8_e0` | 35.08% | 38,354 cyc | x0.86 | 520 B |
| `lz0_b9` | 35.69% | 12,320 cyc | x0.27 | 640 B |
| | | | | |
| **`L5`** | **40.51%** | **28,906 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 39.07% | 46,918 cyc | x1.62 | 446 B |
| `tamp_b9_w8_e0` | 39.78% | 21,057 cyc | x0.73 | 520 B |
| `lz0_b9` | 35.69% | 12,320 cyc | x0.43 | 640 B |
| | | | | |
| **`L4`** | **43.36%** | **19,554 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 43.34% | 194,559 cyc | x9.95 | 318 B |
| `tamp_b9_w8_e0` | 39.78% | 21,057 cyc | x1.08 | 520 B |
| `lz0_b8` | 43.08% | 9,409 cyc | x0.48 | 384 B |
| | | | | |
| **`L3`** | **51.78%** | **8,627 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 50.47% | 53,847 cyc | x6.24 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 19,579 cyc | x2.27 | 520 B |
| `lz0_b8` | 43.08% | 9,409 cyc | x1.09 | 384 B |
| | | | | |
| **`L2`** | **52.04%** | **8,043 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 51.94% | 41,689 cyc | x5.18 | 254 B |
| `tamp_b8_w8_e0` | 46.24% | 19,579 cyc | x2.43 | 520 B |
| `lz0_b8` | 43.08% | 9,409 cyc | x1.17 | 384 B |
| | | | | |
| **`L1`** | **60.58%** | **7,526 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 59.64% | 47,544 cyc | x6.32 | 206 B |
| `tamp_b8_w8_e0` | 46.24% | 19,579 cyc | x2.60 | 520 B |
| `lz0_b7` | 53.84% | 8,103 cyc | x1.08 | 256 B |

</details>

<details>
<summary><strong><code>grammar.lsp</code></strong> (3,721 B)</summary>

![grammar.lsp — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_grammar.lsp.png)

#### `grammar.lsp` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.13%** | **9,565 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 210,494 cyc | x22.0 | 2,238 B |
| `tamp_b12_w10_e1` | 39.08% | 150,496 cyc | x15.7 | 1,312 B |
| `lz0_b12` | 37.33% | 64,499 cyc | x6.74 | 4,224 B |
| | | | | |
| **`L8`** | **39.88%** | **5,136 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 210,494 cyc | x41.0 | 2,238 B |
| `tamp_b12_w9_e1` | 39.64% | 145,171 cyc | x28.3 | 800 B |
| `lz0_b12` | 37.33% | 64,499 cyc | x12.6 | 4,224 B |
| | | | | |
| **`L7`** | **42.33%** | **2,952 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 41.92% | 207,495 cyc | x70.3 | 702 B |
| `tamp_b11_w9_e0` | 41.84% | 72,099 cyc | x24.4 | 776 B |
| `lz0_b11` | 39.99% | 32,050 cyc | x10.9 | 2,176 B |
| | | | | |
| **`L6`** | **48.59%** | **868 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 47.81% | 209,395 cyc | x241 | 318 B |
| `tamp_b10_w8_e0` | 46.20% | 38,338 cyc | x44.2 | 520 B |
| `lz0_b10` | 44.80% | 16,356 cyc | x18.8 | 1,152 B |
| | | | | |
| **`L5`** | **52.65%** | **628 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 50.58% | 62,109 cyc | x98.9 | 318 B |
| `tamp_b9_w8_e0` | 49.93% | 21,750 cyc | x34.6 | 520 B |
| `lz0_b9` | 50.60% | 8,770 cyc | x14.0 | 640 B |
| | | | | |
| **`L4`** | **58.10%** | **523 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 54.23% | 34,316 cyc | x65.6 | 318 B |
| `tamp_b8_w8_e0` | 55.79% | 12,930 cyc | x24.7 | 520 B |
| `lz0_b9` | 50.60% | 8,770 cyc | x16.8 | 640 B |
| | | | | |
| **`L3`** | **71.75%** | **357 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 68.18% | 20,788 cyc | x58.2 | 254 B |
| `tamp_b7_w8_e0` | 66.35% | 8,493 cyc | x23.8 | 520 B |
| `lz0_b7` | 71.30% | 2,430 cyc | x6.80 | 256 B |
| | | | | |
| **`L2`** | **89.76%** | **265 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 84.87% | 12,511 cyc | x47.2 | 222 B |
| `tamp_b6_w8_e0` | 81.51% | 6,169 cyc | x23.3 | 520 B |
| `lz0_b6` | 86.89% | 1,291 cyc | x4.87 | 192 B |
| | | | | |
| **`L1`** | **99.92%** | **232 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 97.37% | 13,233 cyc | x57.1 | 206 B |
| `tamp_b5_w8_e0` | 97.26% | 5,102 cyc | x22.0 | 520 B |
| `lz0_b6` | 86.89% | 1,291 cyc | x5.57 | 192 B |

#### `grammar.lsp` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.13%** | **44,695 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 180,317 cyc | x4.03 | 2,238 B |
| `tamp_b12_w10_e1` | 39.08% | 81,299 cyc | x1.82 | 1,312 B |
| `lz0_b12` | 37.33% | 64,667 cyc | x1.45 | 4,224 B |
| | | | | |
| **`L8`** | **39.88%** | **31,116 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 180,317 cyc | x5.79 | 2,238 B |
| `tamp_b12_w9_e1` | 39.64% | 76,345 cyc | x2.45 | 800 B |
| `lz0_b12` | 37.33% | 64,667 cyc | x2.08 | 4,224 B |
| | | | | |
| **`L7`** | **42.33%** | **16,033 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 41.92% | 177,427 cyc | x11.1 | 702 B |
| `tamp_b11_w9_e0` | 41.84% | 41,395 cyc | x2.58 | 776 B |
| `lz0_b11` | 39.99% | 32,413 cyc | x2.02 | 2,176 B |
| | | | | |
| **`L6`** | **48.59%** | **4,020 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 47.81% | 180,096 cyc | x44.8 | 318 B |
| `tamp_b10_w8_e0` | 46.20% | 24,250 cyc | x6.03 | 520 B |
| `lz0_b10` | 44.80% | 16,960 cyc | x4.22 | 1,152 B |
| | | | | |
| **`L5`** | **52.65%** | **2,472 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 50.58% | 58,711 cyc | x23.7 | 318 B |
| `tamp_b9_w8_e0` | 49.93% | 15,314 cyc | x6.19 | 520 B |
| `lz0_b9` | 50.60% | 9,389 cyc | x3.80 | 640 B |
| | | | | |
| **`L4`** | **58.10%** | **1,887 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 54.23% | 34,326 cyc | x18.2 | 318 B |
| `tamp_b8_w8_e0` | 55.79% | 10,411 cyc | x5.52 | 520 B |
| `lz0_b9` | 50.60% | 9,389 cyc | x4.98 | 640 B |
| | | | | |
| **`L3`** | **71.75%** | **985 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 68.18% | 22,187 cyc | x22.5 | 254 B |
| `tamp_b7_w8_e0` | 66.35% | 8,517 cyc | x8.65 | 520 B |
| `lz0_b7` | 71.30% | 3,088 cyc | x3.13 | 256 B |
| | | | | |
| **`L2`** | **89.76%** | **620 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 84.87% | 16,002 cyc | x25.8 | 222 B |
| `tamp_b6_w8_e0` | 81.51% | 8,067 cyc | x13.0 | 520 B |
| `lz0_b6` | 86.89% | 1,978 cyc | x3.19 | 192 B |
| | | | | |
| **`L1`** | **99.92%** | **546 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 97.37% | 17,276 cyc | x31.7 | 206 B |
| `tamp_b6_w8_e0` | 81.51% | 8,067 cyc | x14.8 | 520 B |
| `lz0_b6` | 86.89% | 1,978 cyc | x3.62 | 192 B |

#### `grammar.lsp` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.13%** | **182,863 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 182,502 cyc | x1.00 | 2,238 B |
| `tamp_b12_w10_e1` | 39.08% | 73,900 cyc | x0.40 | 1,312 B |
| `lz0_b12` | 37.33% | 66,011 cyc | x0.36 | 4,224 B |
| | | | | |
| **`L8`** | **39.88%** | **127,910 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l4` | 40.63%* | 182,502 cyc | x1.43 | 2,238 B |
| `tamp_b12_w9_e1` | 39.64% | 69,111 cyc | x0.54 | 800 B |
| `lz0_b12` | 37.33% | 66,011 cyc | x0.52 | 4,224 B |
| | | | | |
| **`L7`** | **42.33%** | **73,655 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 41.92% | 179,770 cyc | x2.44 | 702 B |
| `tamp_b11_w9_e0` | 41.84% | 43,020 cyc | x0.58 | 776 B |
| `lz0_b11` | 39.99% | 35,898 cyc | x0.49 | 2,176 B |
| | | | | |
| **`L6`** | **48.59%** | **20,453 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 47.81% | 182,900 cyc | x8.94 | 318 B |
| `tamp_b10_w8_e0` | 46.20% | 29,051 cyc | x1.42 | 520 B |
| `lz0_b10` | 44.80% | 21,409 cyc | x1.05 | 1,152 B |
| | | | | |
| **`L5`** | **52.65%** | **12,909 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 50.58% | 77,066 cyc | x5.97 | 318 B |
| `tamp_b9_w8_e0` | 49.93% | 22,448 cyc | x1.74 | 520 B |
| `lz0_b9` | 50.60% | 14,139 cyc | x1.10 | 640 B |
| | | | | |
| **`L4`** | **58.10%** | **9,243 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 54.23% | 55,566 cyc | x6.01 | 318 B |
| `tamp_b8_w8_e0` | 55.79% | 20,919 cyc | x2.26 | 520 B |
| `lz0_b9` | 50.60% | 14,139 cyc | x1.53 | 640 B |
| | | | | |
| **`L3`** | **71.75%** | **4,626 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 68.18% | 51,595 cyc | x11.2 | 254 B |
| `tamp_b8_w8_e0` | 55.79% | 20,919 cyc | x4.52 | 520 B |
| `lz0_b7` | 71.30% | 8,457 cyc | x1.83 | 256 B |
| | | | | |
| **`L2`** | **89.76%** | **3,314 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 84.87% | 51,332 cyc | x15.5 | 222 B |
| `tamp_b8_w8_e0` | 55.79% | 20,919 cyc | x6.31 | 520 B |
| `lz0_b6` | 86.89% | 7,338 cyc | x2.21 | 192 B |
| | | | | |
| **`L1`** | **99.92%** | **2,910 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 97.37% | 56,763 cyc | x19.5 | 206 B |
| `tamp_b8_w8_e0` | 55.79% | 20,919 cyc | x7.19 | 520 B |
| `lz0_b6` | 86.89% | 7,338 cyc | x2.52 | 192 B |

</details>

<details>
<summary><strong><code>hifive-unleashed.dts</code></strong> (2,290 B)</summary>

![hifive-unleashed.dts — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_hifive-unleashed.dts.png)

#### `hifive-unleashed.dts` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **45.94%** | **6,484 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64%* | 168,008 cyc | x25.9 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 96,003 cyc | x14.8 | 544 B |
| `lz0_b11` | 44.02% | 29,448 cyc | x4.54 | 2,176 B |
| | | | | |
| **`L8`** | **46.99%** | **3,789 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64% | 168,008 cyc | x44.3 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 96,003 cyc | x25.3 | 544 B |
| `lz0_b11` | 44.02% | 29,448 cyc | x7.77 | 2,176 B |
| | | | | |
| **`L7`** | **49.65%** | **2,576 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 49.34% | 156,833 cyc | x60.9 | 446 B |
| `tamp_b12_w8_e0` | 48.43% | 90,500 cyc | x35.1 | 520 B |
| `lz0_b10` | 47.60% | 14,765 cyc | x5.73 | 1,152 B |
| | | | | |
| **`L6`** | **55.46%** | **676 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 55.11% | 34,313 cyc | x50.7 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 20,667 cyc | x30.6 | 520 B |
| `lz0_b9` | 51.53% | 7,325 cyc | x10.8 | 640 B |
| | | | | |
| **`L5`** | **57.64%** | **493 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l6` | 55.55% | 34,241 cyc | x69.4 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 20,667 cyc | x41.9 | 520 B |
| `lz0_b9` | 51.53% | 7,325 cyc | x14.9 | 640 B |
| | | | | |
| **`L4`** | **61.31%** | **397 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 61.18% | 35,047 cyc | x88.4 | 318 B |
| `tamp_b9_w8_e0` | 53.49% | 20,667 cyc | x52.1 | 520 B |
| `lz0_b9` | 51.53% | 7,325 cyc | x18.5 | 640 B |
| | | | | |
| **`L3`** | **68.69%** | **325 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 67.73% | 21,553 cyc | x66.2 | 318 B |
| `tamp_b8_w8_e0` | 64.24% | 13,187 cyc | x40.5 | 520 B |
| `lz0_b8` | 65.41% | 4,326 cyc | x13.3 | 384 B |
| | | | | |
| **`L2`** | **96.72%** | **239 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.65% | 12,759 cyc | x53.5 | 222 B |
| `tamp_b6_w8_e0` | 90.22% | 6,171 cyc | x25.9 | 520 B |
| `lz0_b6` | 92.58% | 1,229 cyc | x5.15 | 192 B |
| | | | | |
| **`L1`** | **104.93%** | **219 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 103.62% | 13,808 cyc | x63.2 | 206 B |
| `tamp_b6_w8_e0` | 90.22% | 6,171 cyc | x28.2 | 520 B |
| `lz0_b6` | 92.58% | 1,229 cyc | x5.62 | 192 B |

#### `hifive-unleashed.dts` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **45.94%** | **30,694 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64%* | 146,672 cyc | x4.78 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 53,743 cyc | x1.75 | 544 B |
| `lz0_b11` | 44.02% | 29,966 cyc | x0.98 | 2,176 B |
| | | | | |
| **`L8`** | **46.99%** | **24,172 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64% | 146,672 cyc | x6.07 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 53,743 cyc | x2.22 | 544 B |
| `lz0_b11` | 44.02% | 29,966 cyc | x1.24 | 2,176 B |
| | | | | |
| **`L7`** | **49.65%** | **14,592 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 49.34% | 135,435 cyc | x9.28 | 446 B |
| `tamp_b12_w8_e0` | 48.43% | 51,773 cyc | x3.55 | 520 B |
| `lz0_b10` | 47.60% | 15,491 cyc | x1.06 | 1,152 B |
| | | | | |
| **`L6`** | **55.46%** | **2,780 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 55.11% | 34,222 cyc | x12.3 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 14,816 cyc | x5.33 | 520 B |
| `lz0_b9` | 51.53% | 7,945 cyc | x2.86 | 640 B |
| | | | | |
| **`L5`** | **57.64%** | **1,733 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l6` | 55.55% | 34,080 cyc | x19.7 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 14,816 cyc | x8.55 | 520 B |
| `lz0_b9` | 51.53% | 7,945 cyc | x4.58 | 640 B |
| | | | | |
| **`L4`** | **61.31%** | **1,136 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 61.18% | 35,366 cyc | x31.1 | 318 B |
| `tamp_b9_w8_e0` | 53.49% | 14,816 cyc | x13.0 | 520 B |
| `lz0_b9` | 51.53% | 7,945 cyc | x6.99 | 640 B |
| | | | | |
| **`L3`** | **68.69%** | **826 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 67.73% | 23,245 cyc | x28.1 | 318 B |
| `tamp_b8_w8_e0` | 64.24% | 10,866 cyc | x13.1 | 520 B |
| `lz0_b8` | 65.41% | 4,946 cyc | x5.98 | 384 B |
| | | | | |
| **`L2`** | **96.72%** | **511 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.65% | 16,311 cyc | x31.9 | 222 B |
| `tamp_b6_w8_e0` | 90.22% | 7,938 cyc | x15.5 | 520 B |
| `lz0_b6` | 92.58% | 1,859 cyc | x3.64 | 192 B |
| | | | | |
| **`L1`** | **104.93%** | **487 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 103.62% | 17,804 cyc | x36.6 | 206 B |
| `tamp_b6_w8_e0` | 90.22% | 7,938 cyc | x16.3 | 520 B |
| `lz0_b6` | 92.58% | 1,859 cyc | x3.82 | 192 B |

#### `hifive-unleashed.dts` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **45.94%** | **123,460 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64%* | 154,794 cyc | x1.25 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 51,691 cyc | x0.42 | 544 B |
| `lz0_b11` | 44.02% | 34,755 cyc | x0.28 | 2,176 B |
| | | | | |
| **`L8`** | **46.99%** | **100,469 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w11_l6` | 46.64% | 154,794 cyc | x1.54 | 2,238 B |
| `tamp_b12_w8_e1` | 45.81% | 51,691 cyc | x0.51 | 544 B |
| `lz0_b11` | 44.02% | 34,755 cyc | x0.35 | 2,176 B |
| | | | | |
| **`L7`** | **49.65%** | **73,456 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 49.34% | 143,836 cyc | x1.96 | 446 B |
| `tamp_b12_w8_e0` | 48.43% | 50,058 cyc | x0.68 | 520 B |
| `lz0_b10` | 47.60% | 20,439 cyc | x0.28 | 1,152 B |
| | | | | |
| **`L6`** | **55.46%** | **15,577 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l4` | 55.11% | 60,501 cyc | x3.88 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 23,665 cyc | x1.52 | 520 B |
| `lz0_b9` | 51.53% | 12,594 cyc | x0.81 | 640 B |
| | | | | |
| **`L5`** | **57.64%** | **9,474 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w8_l6` | 55.55% | 60,035 cyc | x6.34 | 446 B |
| `tamp_b9_w8_e0` | 53.49% | 23,665 cyc | x2.50 | 520 B |
| `lz0_b9` | 51.53% | 12,594 cyc | x1.33 | 640 B |
| | | | | |
| **`L4`** | **61.31%** | **5,899 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 61.18% | 64,119 cyc | x10.9 | 318 B |
| `tamp_b9_w8_e0` | 53.49% | 23,665 cyc | x4.01 | 520 B |
| `lz0_b9` | 51.53% | 12,594 cyc | x2.13 | 640 B |
| | | | | |
| **`L3`** | **68.69%** | **4,066 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 67.73% | 52,776 cyc | x13.0 | 318 B |
| `tamp_b8_w8_e0` | 64.24% | 22,015 cyc | x5.41 | 520 B |
| `lz0_b8` | 65.41% | 10,067 cyc | x2.48 | 384 B |
| | | | | |
| **`L2`** | **96.72%** | **2,520 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 89.65% | 53,933 cyc | x21.4 | 222 B |
| `tamp_b8_w8_e0` | 64.24% | 22,015 cyc | x8.74 | 520 B |
| `lz0_b6` | 92.58% | 7,074 cyc | x2.81 | 192 B |
| | | | | |
| **`L1`** | **104.93%** | **2,476 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 103.62% | 59,462 cyc | x24.0 | 206 B |
| `tamp_b8_w8_e0` | 64.24% | 22,015 cyc | x8.89 | 520 B |
| `lz0_b6` | 92.58% | 7,074 cyc | x2.86 | 192 B |

</details>

<details>
<summary><strong><code>hifive_setup.bin</code></strong> (25,296 B)</summary>

![hifive_setup.bin — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_hifive_setup.bin.png)

#### `hifive_setup.bin` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **40.03%** | **48,587 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 947,339 cyc | x19.5 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51%* | 543,989 cyc | x11.2 | 2,336 B |
| `lz0_b12` | 38.33% | 53,049 cyc | x1.09 | 4,224 B |
| | | | | |
| **`L8`** | **40.73%** | **12,467 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 947,339 cyc | x76.0 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51% | 543,989 cyc | x43.6 | 2,336 B |
| `lz0_b11` | 40.70% | 26,634 cyc | x2.14 | 2,176 B |
| | | | | |
| **`L7`** | **43.17%** | **4,460 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 947,339 cyc | x212 | 2,238 B |
| `tamp_b12_w9_e1` | 42.64% | 145,456 cyc | x32.6 | 800 B |
| `lz0_b11` | 40.70% | 26,634 cyc | x5.97 | 2,176 B |
| | | | | |
| **`L6`** | **48.16%** | **963 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 46.51% | 224,183 cyc | x233 | 702 B |
| `tamp_b11_w8_e1` | 48.11% | 76,148 cyc | x79.1 | 544 B |
| `lz0_b10` | 43.46% | 13,688 cyc | x14.2 | 1,152 B |
| | | | | |
| **`L5`** | **50.34%** | **659 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w9_l6` | 49.65% | 68,061 cyc | x103 | 702 B |
| `tamp_b10_w8_e1` | 49.33% | 41,657 cyc | x63.2 | 544 B |
| `lz0_b9` | 49.26% | 7,282 cyc | x11.1 | 640 B |
| | | | | |
| **`L4`** | **52.92%** | **546 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 52.13% | 66,468 cyc | x122 | 446 B |
| `tamp_b10_w8_e0` | 52.38% | 40,019 cyc | x73.2 | 520 B |
| `lz0_b9` | 49.26% | 7,282 cyc | x13.3 | 640 B |
| | | | | |
| **`L3`** | **59.72%** | **397 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 58.70% | 34,570 cyc | x87.2 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 12,615 cyc | x31.8 | 520 B |
| `lz0_b8` | 53.83% | 3,816 cyc | x9.62 | 384 B |
| | | | | |
| **`L2`** | **60.89%** | **380 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 60.03% | 18,361 cyc | x48.3 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 12,615 cyc | x33.2 | 520 B |
| `lz0_b7` | 59.86% | 2,042 cyc | x5.37 | 256 B |
| | | | | |
| **`L1`** | **69.84%** | **339 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 68.08% | 10,425 cyc | x30.8 | 206 B |
| `tamp_b7_w8_e0` | 64.96% | 8,185 cyc | x24.2 | 520 B |
| `lz0_b6` | 66.49% | 1,146 cyc | x3.38 | 192 B |

#### `hifive_setup.bin` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **40.03%** | **197,838 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 822,488 cyc | x4.16 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51%* | 306,176 cyc | x1.55 | 2,336 B |
| `lz0_b12` | 38.33% | 53,572 cyc | x0.27 | 4,224 B |
| | | | | |
| **`L8`** | **40.73%** | **75,102 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 822,488 cyc | x11.0 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51% | 306,176 cyc | x4.08 | 2,336 B |
| `lz0_b11` | 40.70% | 27,186 cyc | x0.36 | 2,176 B |
| | | | | |
| **`L7`** | **43.17%** | **28,635 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 822,488 cyc | x28.7 | 2,238 B |
| `tamp_b12_w9_e1` | 42.64% | 79,974 cyc | x2.79 | 800 B |
| `lz0_b11` | 40.70% | 27,186 cyc | x0.95 | 2,176 B |
| | | | | |
| **`L6`** | **48.16%** | **4,720 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 46.51% | 197,673 cyc | x41.9 | 702 B |
| `tamp_b11_w8_e1` | 48.11% | 44,187 cyc | x9.36 | 544 B |
| `lz0_b10` | 43.46% | 14,280 cyc | x3.03 | 1,152 B |
| | | | | |
| **`L5`** | **50.34%** | **2,650 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w9_l6` | 49.65% | 60,844 cyc | x23.0 | 702 B |
| `tamp_b10_w8_e1` | 49.33% | 24,880 cyc | x9.39 | 544 B |
| `lz0_b9` | 49.26% | 7,841 cyc | x2.96 | 640 B |
| | | | | |
| **`L4`** | **52.92%** | **2,151 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 52.13% | 59,549 cyc | x27.7 | 446 B |
| `tamp_b10_w8_e0` | 52.38% | 24,656 cyc | x11.5 | 520 B |
| `lz0_b9` | 49.26% | 7,841 cyc | x3.65 | 640 B |
| | | | | |
| **`L3`** | **59.72%** | **1,214 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 58.70% | 34,195 cyc | x28.2 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 10,227 cyc | x8.43 | 520 B |
| `lz0_b8` | 53.83% | 4,404 cyc | x3.63 | 384 B |
| | | | | |
| **`L2`** | **60.89%** | **1,105 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 60.03% | 19,573 cyc | x17.7 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 10,227 cyc | x9.25 | 520 B |
| `lz0_b7` | 59.86% | 2,640 cyc | x2.39 | 256 B |
| | | | | |
| **`L1`** | **69.84%** | **959 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 68.08% | 12,975 cyc | x13.5 | 206 B |
| `tamp_b7_w8_e0` | 64.96% | 8,092 cyc | x8.44 | 520 B |
| `lz0_b6` | 66.49% | 1,757 cyc | x1.83 | 192 B |

#### `hifive_setup.bin` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **40.03%** | **1,155,259 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 887,718 cyc | x0.77 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51%* | 299,738 cyc | x0.26 | 2,336 B |
| `lz0_b12` | 38.33% | 58,415 cyc | x0.05 | 4,224 B |
| | | | | |
| **`L8`** | **40.73%** | **485,709 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 887,718 cyc | x1.83 | 2,238 B |
| `tamp_b14_w11_e1` | 40.51% | 299,738 cyc | x0.62 | 2,336 B |
| `lz0_b11` | 40.70% | 31,367 cyc | x0.06 | 2,176 B |
| | | | | |
| **`L7`** | **43.17%** | **190,801 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 43.97%* | 887,718 cyc | x4.65 | 2,238 B |
| `tamp_b12_w9_e1` | 42.64% | 79,768 cyc | x0.42 | 800 B |
| `lz0_b11` | 40.70% | 31,367 cyc | x0.16 | 2,176 B |
| | | | | |
| **`L6`** | **48.16%** | **32,336 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 46.51% | 219,450 cyc | x6.79 | 702 B |
| `tamp_b11_w8_e1` | 48.11% | 47,822 cyc | x1.48 | 544 B |
| `lz0_b10` | 43.46% | 19,002 cyc | x0.59 | 1,152 B |
| | | | | |
| **`L5`** | **50.34%** | **17,723 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w9_l6` | 49.65% | 86,593 cyc | x4.89 | 702 B |
| `tamp_b10_w8_e1` | 49.33% | 31,718 cyc | x1.79 | 544 B |
| `lz0_b9` | 49.26% | 12,565 cyc | x0.71 | 640 B |
| | | | | |
| **`L4`** | **52.92%** | **14,240 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 52.13% | 85,015 cyc | x5.97 | 446 B |
| `tamp_b10_w8_e0` | 52.38% | 31,515 cyc | x2.21 | 520 B |
| `lz0_b9` | 49.26% | 12,565 cyc | x0.88 | 640 B |
| | | | | |
| **`L3`** | **59.72%** | **7,552 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 58.70% | 61,097 cyc | x8.09 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 20,722 cyc | x2.74 | 520 B |
| `lz0_b8` | 53.83% | 9,035 cyc | x1.20 | 384 B |
| | | | | |
| **`L2`** | **60.89%** | **6,883 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 60.03% | 46,330 cyc | x6.73 | 254 B |
| `tamp_b8_w8_e0` | 58.37% | 20,722 cyc | x3.01 | 520 B |
| `lz0_b7` | 59.86% | 7,370 cyc | x1.07 | 256 B |
| | | | | |
| **`L1`** | **69.84%** | **5,852 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w4_l3` | 68.08% | 42,844 cyc | x7.32 | 206 B |
| `tamp_b8_w8_e0` | 58.37% | 20,722 cyc | x3.54 | 520 B |
| `lz0_b6` | 66.49% | 6,651 cyc | x1.14 | 192 B |

</details>

<details>
<summary><strong><code>rv32i_add.bin</code></strong> (8,708 B)</summary>

![rv32i_add.bin — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_rv32i_add.bin.png)

#### `rv32i_add.bin` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **12.26%** | **200,109 cyc** | **-** | **104 B** |
| `heatshrink_b9_i16_w7_l6` | 12.18% | 15,573 cyc | x0.08 | 318 B |
| `tamp_b8_w8_e1` | 12.12% | 10,099 cyc | x0.05 | 544 B |
| `lz0_b8` | 10.96% | 1,951 cyc | x0.01 | 384 B |
| | | | | |
| **`L8`** | **13.00%** | **232,682 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 12.86% | 8,292 cyc | x0.04 | 318 B |
| `tamp_b8_w8_e1` | 12.12% | 10,099 cyc | x0.04 | 544 B |
| `lz0_b8` | 10.96% | 1,951 cyc | x0.01 | 384 B |
| | | | | |
| **`L7`** | **15.76%** | **5,927 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w7_l6` | 14.30% | 4,815 cyc | x0.81 | 318 B |
| `tamp_b7_w8_e1` | 14.54% | 6,912 cyc | x1.17 | 544 B |
| `lz0_b7` | 13.50% | 1,113 cyc | x0.19 | 256 B |
| | | | | |
| **`L6`** | **19.64%** | **1,282 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 4,939 cyc | x3.85 | 222 B |
| `tamp_b14_w8_e0` | 19.52% | 293,383 cyc | x229 | 520 B |
| `lz0_b6` | 16.87% | 699 cyc | x0.55 | 192 B |
| | | | | |
| **`L5`** | **19.77%** | **835 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 4,939 cyc | x5.92 | 222 B |
| `tamp_b12_w8_e0` | 19.75% | 133,573 cyc | x160 | 520 B |
| `lz0_b6` | 16.87% | 699 cyc | x0.84 | 192 B |
| | | | | |
| **`L4`** | **19.95%** | **949 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 4,939 cyc | x5.20 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 67,228 cyc | x70.8 | 520 B |
| `lz0_b6` | 16.87% | 699 cyc | x0.74 | 192 B |
| | | | | |
| **`L3`** | **20.60%** | **557 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 20.02% | 2,840 cyc | x5.10 | 222 B |
| `tamp_b10_w8_e0` | 20.31% | 36,010 cyc | x64.6 | 520 B |
| `lz0_b6` | 16.87% | 699 cyc | x1.25 | 192 B |
| | | | | |
| **`L2`** | **19.92%** | **489 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 4,939 cyc | x10.1 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 67,228 cyc | x137 | 520 B |
| `lz0_b6` | 16.87% | 699 cyc | x1.43 | 192 B |
| | | | | |
| **`L1`** | **28.03%** | **450 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 27.89% | 1,940 cyc | x4.31 | 206 B |
| `tamp_b7_w8_e0` | 25.90% | 7,602 cyc | x16.9 | 520 B |
| `lz0_b5` | 24.80% | 498 cyc | x1.11 | 160 B |

#### `rv32i_add.bin` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **12.26%** | **228,770 cyc** | **-** | **104 B** |
| `heatshrink_b9_i16_w7_l6` | 12.18% | 12,802 cyc | x0.06 | 318 B |
| `tamp_b8_w8_e1` | 12.12% | 6,255 cyc | x0.03 | 544 B |
| `lz0_b8` | 10.96% | 2,448 cyc | x0.01 | 384 B |
| | | | | |
| **`L8`** | **13.00%** | **266,500 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 12.86% | 7,657 cyc | x0.03 | 318 B |
| `tamp_b8_w8_e1` | 12.12% | 6,255 cyc | x0.02 | 544 B |
| `lz0_b8` | 10.96% | 2,448 cyc | x0.01 | 384 B |
| | | | | |
| **`L7`** | **15.76%** | **39,422 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w7_l6` | 14.30% | 5,265 cyc | x0.13 | 318 B |
| `tamp_b7_w8_e1` | 14.54% | 5,730 cyc | x0.15 | 544 B |
| `lz0_b7` | 13.50% | 1,556 cyc | x0.04 | 256 B |
| | | | | |
| **`L6`** | **19.64%** | **7,335 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 5,521 cyc | x0.75 | 222 B |
| `tamp_b14_w8_e0` | 19.52% | 131,627 cyc | x17.9 | 520 B |
| `lz0_b6` | 16.87% | 1,166 cyc | x0.16 | 192 B |
| | | | | |
| **`L5`** | **19.77%** | **3,410 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 5,521 cyc | x1.62 | 222 B |
| `tamp_b12_w8_e0` | 19.75% | 60,881 cyc | x17.9 | 520 B |
| `lz0_b6` | 16.87% | 1,166 cyc | x0.34 | 192 B |
| | | | | |
| **`L4`** | **19.95%** | **4,936 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 5,521 cyc | x1.12 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 33,019 cyc | x6.69 | 520 B |
| `lz0_b6` | 16.87% | 1,166 cyc | x0.24 | 192 B |
| | | | | |
| **`L3`** | **20.60%** | **2,158 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 20.02% | 4,068 cyc | x1.88 | 222 B |
| `tamp_b10_w8_e0` | 20.31% | 17,756 cyc | x8.23 | 520 B |
| `lz0_b6` | 16.87% | 1,166 cyc | x0.54 | 192 B |
| | | | | |
| **`L2`** | **19.92%** | **1,585 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 5,521 cyc | x3.48 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 33,019 cyc | x20.8 | 520 B |
| `lz0_b6` | 16.87% | 1,166 cyc | x0.74 | 192 B |
| | | | | |
| **`L1`** | **28.03%** | **1,611 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 27.89% | 3,764 cyc | x2.34 | 206 B |
| `tamp_b7_w8_e0` | 25.90% | 6,790 cyc | x4.21 | 520 B |
| `lz0_b5` | 24.80% | 1,000 cyc | x0.62 | 160 B |

#### `rv32i_add.bin` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **12.26%** | **359,085 cyc** | **-** | **104 B** |
| `heatshrink_b9_i16_w7_l6` | 12.18% | 21,590 cyc | x0.06 | 318 B |
| `tamp_b9_w8_e1` | 10.62% | 10,754 cyc | x0.03 | 544 B |
| `lz0_b8` | 10.96% | 5,393 cyc | x0.02 | 384 B |
| | | | | |
| **`L8`** | **13.00%** | **419,390 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 12.86% | 16,603 cyc | x0.04 | 318 B |
| `tamp_b9_w8_e1` | 10.62% | 10,754 cyc | x0.03 | 544 B |
| `lz0_b8` | 10.96% | 5,393 cyc | x0.01 | 384 B |
| | | | | |
| **`L7`** | **15.76%** | **208,546 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w7_l6` | 14.30% | 14,850 cyc | x0.07 | 318 B |
| `tamp_b9_w8_e1` | 10.62% | 10,754 cyc | x0.05 | 544 B |
| `lz0_b7` | 13.50% | 4,650 cyc | x0.02 | 256 B |
| | | | | |
| **`L6`** | **19.64%** | **56,542 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 16,452 cyc | x0.29 | 222 B |
| `tamp_b14_w8_e0` | 19.52% | 116,050 cyc | x2.05 | 520 B |
| `lz0_b6` | 16.87% | 4,536 cyc | x0.08 | 192 B |
| | | | | |
| **`L5`** | **19.77%** | **24,305 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 16,452 cyc | x0.68 | 222 B |
| `tamp_b12_w8_e0` | 19.75% | 58,242 cyc | x2.40 | 520 B |
| `lz0_b6` | 16.87% | 4,536 cyc | x0.19 | 192 B |
| | | | | |
| **`L4`** | **19.95%** | **37,289 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 16,452 cyc | x0.44 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 34,127 cyc | x0.92 | 520 B |
| `lz0_b6` | 16.87% | 4,536 cyc | x0.12 | 192 B |
| | | | | |
| **`L3`** | **20.60%** | **15,070 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 20.02% | 15,700 cyc | x1.04 | 222 B |
| `tamp_b10_w8_e0` | 20.31% | 22,048 cyc | x1.46 | 520 B |
| `lz0_b6` | 16.87% | 4,536 cyc | x0.30 | 192 B |
| | | | | |
| **`L2`** | **19.92%** | **10,466 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 18.42% | 16,452 cyc | x1.57 | 222 B |
| `tamp_b11_w8_e0` | 19.91% | 34,127 cyc | x3.26 | 520 B |
| `lz0_b6` | 16.87% | 4,536 cyc | x0.43 | 192 B |
| | | | | |
| **`L1`** | **28.03%** | **11,037 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 24.60% | 18,686 cyc | x1.69 | 206 B |
| `tamp_b8_w8_e0` | 23.11% | 15,612 cyc | x1.41 | 520 B |
| `lz0_b5` | 24.80% | 4,926 cyc | x0.45 | 160 B |

</details>

<details>
<summary><strong><code>rv32i_fence_i.bin</code></strong> (4,232 B)</summary>

![rv32i_fence_i.bin — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_rv32i_fence_i.bin.png)

#### `rv32i_fence_i.bin` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **7.25%** | **102,782 cyc** | **-** | **104 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 7,247 cyc | x0.07 | 318 B |
| `tamp_b8_w8_e1` | 6.76% | 9,871 cyc | x0.10 | 544 B |
| `lz0_b8` | 4.99% | 1,772 cyc | x0.02 | 384 B |
| | | | | |
| **`L8`** | **8.10%** | **120,527 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 7,247 cyc | x0.06 | 318 B |
| `tamp_b8_w8_e1` | 6.76% | 9,871 cyc | x0.08 | 544 B |
| `lz0_b7` | 7.96% | 1,050 cyc | x0.01 | 256 B |
| | | | | |
| **`L7`** | **10.89%** | **2,476 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w5_l4` | 10.87% | 130,412 cyc | x52.7 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 6,770 cyc | x2.73 | 544 B |
| `lz0_b7` | 7.96% | 1,050 cyc | x0.42 | 256 B |
| | | | | |
| **`L6`** | **14.30%** | **1,385 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 2,628 cyc | x1.90 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 6,770 cyc | x4.89 | 544 B |
| `lz0_b6` | 11.22% | 675 cyc | x0.49 | 192 B |
| | | | | |
| **`L5`** | **14.60%** | **955 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 2,628 cyc | x2.75 | 222 B |
| `tamp_b6_w8_e1` | 14.51% | 5,408 cyc | x5.66 | 544 B |
| `lz0_b6` | 11.22% | 675 cyc | x0.71 | 192 B |
| | | | | |
| **`L4`** | **14.84%** | **943 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 2,628 cyc | x2.79 | 222 B |
| `tamp_b6_w8_e1` | 14.51% | 5,408 cyc | x5.73 | 544 B |
| `lz0_b6` | 11.22% | 675 cyc | x0.72 | 192 B |
| | | | | |
| **`L3`** | **15.36%** | **524 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 2,628 cyc | x5.02 | 222 B |
| `tamp_b14_w8_e0` | 15.26% | 135,548 cyc | x259 | 520 B |
| `lz0_b6` | 11.22% | 675 cyc | x1.29 | 192 B |
| | | | | |
| **`L2`** | **14.51%** | **469 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 2,628 cyc | x5.61 | 222 B |
| `tamp_b6_w8_e1` | 14.51% | 5,408 cyc | x11.5 | 544 B |
| `lz0_b6` | 11.22% | 675 cyc | x1.44 | 192 B |
| | | | | |
| **`L1`** | **22.73%** | **459 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 21.98% | 1,813 cyc | x3.95 | 206 B |
| `tamp_b7_w8_e0` | 20.94% | 7,487 cyc | x16.3 | 520 B |
| `lz0_b5` | 19.23% | 492 cyc | x1.07 | 160 B |

#### `rv32i_fence_i.bin` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **7.25%** | **104,688 cyc** | **-** | **104 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 5,753 cyc | x0.05 | 318 B |
| `tamp_b8_w8_e1` | 6.76% | 5,741 cyc | x0.05 | 544 B |
| `lz0_b8` | 4.99% | 2,063 cyc | x0.02 | 384 B |
| | | | | |
| **`L8`** | **8.10%** | **122,729 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 5,753 cyc | x0.05 | 318 B |
| `tamp_b8_w8_e1` | 6.76% | 5,741 cyc | x0.05 | 544 B |
| `lz0_b7` | 7.96% | 1,380 cyc | x0.01 | 256 B |
| | | | | |
| **`L7`** | **10.89%** | **13,283 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w5_l4` | 10.87% | 93,737 cyc | x7.06 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 5,354 cyc | x0.40 | 544 B |
| `lz0_b7` | 7.96% | 1,380 cyc | x0.10 | 256 B |
| | | | | |
| **`L6`** | **14.30%** | **9,406 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 3,237 cyc | x0.34 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 5,354 cyc | x0.57 | 544 B |
| `lz0_b6` | 11.22% | 1,055 cyc | x0.11 | 192 B |
| | | | | |
| **`L5`** | **14.60%** | **5,823 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 3,237 cyc | x0.56 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 5,354 cyc | x0.92 | 544 B |
| `lz0_b6` | 11.22% | 1,055 cyc | x0.18 | 192 B |
| | | | | |
| **`L4`** | **14.84%** | **5,724 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 3,237 cyc | x0.57 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 5,354 cyc | x0.94 | 544 B |
| `lz0_b6` | 11.22% | 1,055 cyc | x0.18 | 192 B |
| | | | | |
| **`L3`** | **15.36%** | **2,038 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 3,237 cyc | x1.59 | 222 B |
| `tamp_b14_w8_e0` | 15.26% | 58,613 cyc | x28.8 | 520 B |
| `lz0_b6` | 11.22% | 1,055 cyc | x0.52 | 192 B |
| | | | | |
| **`L2`** | **14.51%** | **1,550 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 3,237 cyc | x2.09 | 222 B |
| `tamp_b7_w8_e1` | 9.12% | 5,354 cyc | x3.45 | 544 B |
| `lz0_b6` | 11.22% | 1,055 cyc | x0.68 | 192 B |
| | | | | |
| **`L1`** | **22.73%** | **1,540 cyc** | **-** | **112 B** |
| `heatshrink_b5_i16_w4_l3` | 21.98% | 3,257 cyc | x2.11 | 206 B |
| `tamp_b7_w8_e0` | 20.94% | 6,529 cyc | x4.24 | 520 B |
| `lz0_b5` | 19.23% | 979 cyc | x0.64 | 160 B |

#### `rv32i_fence_i.bin` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **7.25%** | **99,194 cyc** | **-** | **104 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 11,990 cyc | x0.12 | 318 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.09 | 544 B |
| `lz0_b8` | 4.99% | 4,793 cyc | x0.05 | 384 B |
| | | | | |
| **`L8`** | **8.10%** | **115,879 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l6` | 6.85% | 11,990 cyc | x0.10 | 318 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.08 | 544 B |
| `lz0_b7` | 7.96% | 4,317 cyc | x0.04 | 256 B |
| | | | | |
| **`L7`** | **10.89%** | **55,279 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w5_l4` | 10.87% | 94,073 cyc | x1.70 | 222 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.16 | 544 B |
| `lz0_b7` | 7.96% | 4,317 cyc | x0.08 | 256 B |
| | | | | |
| **`L6`** | **14.30%** | **71,686 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 12,644 cyc | x0.18 | 222 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.13 | 544 B |
| `lz0_b6` | 11.22% | 4,307 cyc | x0.06 | 192 B |
| | | | | |
| **`L5`** | **14.60%** | **43,624 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 12,644 cyc | x0.29 | 222 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.21 | 544 B |
| `lz0_b6` | 11.22% | 4,307 cyc | x0.10 | 192 B |
| | | | | |
| **`L4`** | **14.84%** | **42,878 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 12,644 cyc | x0.29 | 222 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.21 | 544 B |
| `lz0_b6` | 11.22% | 4,307 cyc | x0.10 | 192 B |
| | | | | |
| **`L3`** | **15.36%** | **13,881 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 12,644 cyc | x0.91 | 222 B |
| `tamp_b14_w8_e0` | 15.26% | 51,452 cyc | x3.71 | 520 B |
| `lz0_b6` | 11.22% | 4,307 cyc | x0.31 | 192 B |
| | | | | |
| **`L2`** | **14.51%** | **9,960 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w5_l4` | 14.18% | 12,644 cyc | x1.27 | 222 B |
| `tamp_b9_w8_e1` | 5.41% | 9,079 cyc | x0.91 | 544 B |
| `lz0_b6` | 11.22% | 4,307 cyc | x0.43 | 192 B |
| | | | | |
| **`L1`** | **22.73%** | **9,949 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 18.62% | 15,710 cyc | x1.58 | 206 B |
| `tamp_b8_w8_e0` | 18.29% | 14,724 cyc | x1.48 | 520 B |
| `lz0_b5` | 19.23% | 4,836 cyc | x0.49 | 160 B |

</details>

<details>
<summary><strong><code>speed_7578.csv</code></strong> (25,928 B)</summary>

![speed_7578.csv — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_speed_7578.csv.png)

#### `speed_7578.csv` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **18.71%** | **57,826 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 543,896 cyc | x9.41 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 510,772 cyc | x8.83 | 800 B |
| `lz0_b14` | 19.49%* | 172,875 cyc | x2.99 | 16,512 B |
| | | | | |
| **`L8`** | **19.42%** | **15,709 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 543,896 cyc | x34.6 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 510,772 cyc | x32.5 | 800 B |
| `lz0_b14` | 19.49%* | 172,875 cyc | x11.0 | 16,512 B |
| | | | | |
| **`L7`** | **21.37%** | **5,279 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20% | 543,896 cyc | x103 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 510,772 cyc | x96.8 | 800 B |
| `lz0_b11` | 20.93% | 24,820 cyc | x4.70 | 2,176 B |
| | | | | |
| **`L6`** | **25.99%** | **1,680 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w5_l4` | 25.90% | 165,012 cyc | x98.2 | 222 B |
| `tamp_b11_w8_e0` | 25.13% | 68,983 cyc | x41.1 | 520 B |
| `lz0_b9` | 25.11% | 6,549 cyc | x3.90 | 640 B |
| | | | | |
| **`L5`** | **32.54%** | **945 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 29.71% | 25,658 cyc | x27.2 | 222 B |
| `tamp_b9_w8_e0` | 29.43% | 21,165 cyc | x22.4 | 520 B |
| `lz0_b8` | 30.19% | 3,448 cyc | x3.65 | 384 B |
| | | | | |
| **`L4`** | **36.25%** | **746 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 34.08% | 14,553 cyc | x19.5 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 12,461 cyc | x16.7 | 520 B |
| `lz0_b8` | 30.19% | 3,448 cyc | x4.62 | 384 B |
| | | | | |
| **`L3`** | **42.98%** | **673 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 8,911 cyc | x13.2 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 12,461 cyc | x18.5 | 520 B |
| `lz0_b7` | 39.85% | 1,905 cyc | x2.83 | 256 B |
| | | | | |
| **`L2`** | **49.09%** | **607 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 8,911 cyc | x14.7 | 222 B |
| `tamp_b7_w8_e0` | 45.58% | 8,048 cyc | x13.3 | 520 B |
| `lz0_b7` | 39.85% | 1,905 cyc | x3.14 | 256 B |
| | | | | |
| **`L1`** | **56.98%** | **485 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 8,911 cyc | x18.4 | 222 B |
| `tamp_b7_w8_e0` | 45.58% | 8,048 cyc | x16.6 | 520 B |
| `lz0_b7` | 39.85% | 1,905 cyc | x3.92 | 256 B |

#### `speed_7578.csv` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **18.71%** | **289,381 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 403,287 cyc | x1.39 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 226,923 cyc | x0.78 | 800 B |
| `lz0_b14` | 19.49%* | 170,547 cyc | x0.59 | 16,512 B |
| | | | | |
| **`L8`** | **19.42%** | **97,078 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 403,287 cyc | x4.15 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 226,923 cyc | x2.34 | 800 B |
| `lz0_b14` | 19.49%* | 170,547 cyc | x1.76 | 16,512 B |
| | | | | |
| **`L7`** | **21.37%** | **32,249 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20% | 403,287 cyc | x12.5 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 226,923 cyc | x7.04 | 800 B |
| `lz0_b11` | 20.93% | 25,445 cyc | x0.79 | 2,176 B |
| | | | | |
| **`L6`** | **25.99%** | **8,912 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w5_l4` | 25.90% | 130,520 cyc | x14.6 | 222 B |
| `tamp_b11_w8_e0` | 25.13% | 33,771 cyc | x3.79 | 520 B |
| `lz0_b9` | 25.11% | 7,088 cyc | x0.80 | 640 B |
| | | | | |
| **`L5`** | **32.54%** | **4,190 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 29.71% | 22,255 cyc | x5.31 | 222 B |
| `tamp_b9_w8_e0` | 29.43% | 12,464 cyc | x2.97 | 520 B |
| `lz0_b8` | 30.19% | 4,000 cyc | x0.95 | 384 B |
| | | | | |
| **`L4`** | **36.25%** | **2,965 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 34.08% | 14,208 cyc | x4.79 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 9,010 cyc | x3.04 | 520 B |
| `lz0_b8` | 30.19% | 4,000 cyc | x1.35 | 384 B |
| | | | | |
| **`L3`** | **42.98%** | **2,396 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 10,203 cyc | x4.26 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 9,010 cyc | x3.76 | 520 B |
| `lz0_b7` | 39.85% | 2,424 cyc | x1.01 | 256 B |
| | | | | |
| **`L2`** | **49.09%** | **2,128 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 10,203 cyc | x4.80 | 222 B |
| `tamp_b7_w8_e0` | 45.58% | 7,393 cyc | x3.48 | 520 B |
| `lz0_b7` | 39.85% | 2,424 cyc | x1.14 | 256 B |
| | | | | |
| **`L1`** | **56.98%** | **1,841 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 10,203 cyc | x5.54 | 222 B |
| `tamp_b7_w8_e0` | 45.58% | 7,393 cyc | x4.02 | 520 B |
| `lz0_b7` | 39.85% | 2,424 cyc | x1.32 | 256 B |

#### `speed_7578.csv` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **18.71%** | **1,318,030 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 401,769 cyc | x0.30 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 199,755 cyc | x0.15 | 800 B |
| `lz0_b14` | 19.49%* | 174,684 cyc | x0.13 | 16,512 B |
| | | | | |
| **`L8`** | **19.42%** | **436,304 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20%* | 401,769 cyc | x0.92 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 199,755 cyc | x0.46 | 800 B |
| `lz0_b14` | 19.49%* | 174,684 cyc | x0.40 | 16,512 B |
| | | | | |
| **`L7`** | **21.37%** | **190,806 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 21.20% | 401,769 cyc | x2.11 | 446 B |
| `tamp_b14_w9_e1` | 23.35%* | 199,755 cyc | x1.05 | 800 B |
| `lz0_b11` | 20.93% | 29,359 cyc | x0.15 | 2,176 B |
| | | | | |
| **`L6`** | **25.99%** | **54,556 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w5_l4` | 25.90% | 148,799 cyc | x2.73 | 222 B |
| `tamp_b11_w8_e0` | 25.13% | 36,262 cyc | x0.66 | 520 B |
| `lz0_b9` | 25.11% | 11,249 cyc | x0.21 | 640 B |
| | | | | |
| **`L5`** | **32.54%** | **26,329 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 29.71% | 37,661 cyc | x1.43 | 222 B |
| `tamp_b9_w8_e0` | 29.43% | 18,582 cyc | x0.71 | 520 B |
| `lz0_b8` | 30.19% | 8,253 cyc | x0.31 | 384 B |
| | | | | |
| **`L4`** | **36.25%** | **18,477 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 34.08% | 31,296 cyc | x1.69 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 17,385 cyc | x0.94 | 520 B |
| `lz0_b8` | 30.19% | 8,253 cyc | x0.45 | 384 B |
| | | | | |
| **`L3`** | **42.98%** | **14,749 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 30,676 cyc | x2.08 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 17,385 cyc | x1.18 | 520 B |
| `lz0_b7` | 39.85% | 6,937 cyc | x0.47 | 256 B |
| | | | | |
| **`L2`** | **49.09%** | **13,896 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 30,676 cyc | x2.21 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 17,385 cyc | x1.25 | 520 B |
| `lz0_b7` | 39.85% | 6,937 cyc | x0.50 | 256 B |
| | | | | |
| **`L1`** | **56.98%** | **12,132 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 42.85% | 30,676 cyc | x2.53 | 222 B |
| `tamp_b8_w8_e0` | 35.16% | 17,385 cyc | x1.43 | 520 B |
| `lz0_b7` | 39.85% | 6,937 cyc | x0.57 | 256 B |

</details>

<details>
<summary><strong><code>test.dtb</code></strong> (1,805 B)</summary>

![test.dtb — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_test.dtb.png)

#### `test.dtb` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **32.47%** | **7,367 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 87,998 cyc | x11.9 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 68,234 cyc | x9.26 | 776 B |
| `lz0_b10` | 30.19% | 12,686 cyc | x1.72 | 1,152 B |
| | | | | |
| **`L8`** | **33.35%** | **6,480 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 87,998 cyc | x13.6 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 68,234 cyc | x10.5 | 776 B |
| `lz0_b10` | 30.19% | 12,686 cyc | x1.96 | 1,152 B |
| | | | | |
| **`L7`** | **35.40%** | **3,801 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 35.18% | 90,645 cyc | x23.8 | 446 B |
| `tamp_b12_w9_e0` | 32.08% | 68,234 cyc | x18.0 | 776 B |
| `lz0_b10` | 30.19% | 12,686 cyc | x3.34 | 1,152 B |
| | | | | |
| **`L6`** | **40.61%** | **995 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 38.45% | 48,170 cyc | x48.4 | 318 B |
| `tamp_b10_w8_e0` | 39.28% | 34,325 cyc | x34.5 | 520 B |
| `lz0_b9` | 35.84% | 7,084 cyc | x7.12 | 640 B |
| | | | | |
| **`L5`** | **44.60%** | **822 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 42.38% | 27,808 cyc | x33.8 | 318 B |
| `tamp_b9_w8_e0` | 43.27% | 20,160 cyc | x24.5 | 520 B |
| `lz0_b8` | 43.88% | 4,232 cyc | x5.15 | 384 B |
| | | | | |
| **`L4`** | **48.81%** | **642 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 45.76% | 16,584 cyc | x25.8 | 318 B |
| `tamp_b8_w8_e0` | 48.03% | 12,768 cyc | x19.9 | 520 B |
| `lz0_b8` | 43.88% | 4,232 cyc | x6.59 | 384 B |
| | | | | |
| **`L3`** | **57.34%** | **406 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 57.29% | 127,553 cyc | x314 | 206 B |
| `tamp_b7_w8_e0` | 56.73% | 8,138 cyc | x20.0 | 520 B |
| `lz0_b7` | 52.08% | 2,373 cyc | x5.84 | 256 B |
| | | | | |
| **`L2`** | **56.12%** | **412 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 54.63% | 9,033 cyc | x21.9 | 222 B |
| `tamp_b8_w8_e0` | 48.03% | 12,768 cyc | x31.0 | 520 B |
| `lz0_b7` | 52.08% | 2,373 cyc | x5.76 | 256 B |
| | | | | |
| **`L1`** | **62.99%** | **397 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 61.44% | 5,135 cyc | x12.9 | 206 B |
| `tamp_b7_w8_e0` | 56.73% | 8,138 cyc | x20.5 | 520 B |
| `lz0_b6` | 61.44% | 1,371 cyc | x3.45 | 192 B |

#### `test.dtb` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **32.47%** | **41,916 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 69,336 cyc | x1.65 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 35,159 cyc | x0.84 | 776 B |
| `lz0_b10` | 30.19% | 13,145 cyc | x0.31 | 1,152 B |
| | | | | |
| **`L8`** | **33.35%** | **42,254 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 69,336 cyc | x1.64 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 35,159 cyc | x0.83 | 776 B |
| `lz0_b10` | 30.19% | 13,145 cyc | x0.31 | 1,152 B |
| | | | | |
| **`L7`** | **35.40%** | **22,268 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 35.18% | 71,965 cyc | x3.23 | 446 B |
| `tamp_b12_w9_e0` | 32.08% | 35,159 cyc | x1.58 | 776 B |
| `lz0_b10` | 30.19% | 13,145 cyc | x0.59 | 1,152 B |
| | | | | |
| **`L6`** | **40.61%** | **5,035 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 38.45% | 42,450 cyc | x8.43 | 318 B |
| `tamp_b10_w8_e0` | 39.28% | 20,352 cyc | x4.04 | 520 B |
| `lz0_b9` | 35.84% | 7,666 cyc | x1.52 | 640 B |
| | | | | |
| **`L5`** | **44.60%** | **3,774 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 42.38% | 26,454 cyc | x7.01 | 318 B |
| `tamp_b9_w8_e0` | 43.27% | 13,714 cyc | x3.63 | 520 B |
| `lz0_b8` | 43.88% | 4,800 cyc | x1.27 | 384 B |
| | | | | |
| **`L4`** | **48.81%** | **2,686 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 45.76% | 16,993 cyc | x6.33 | 318 B |
| `tamp_b8_w8_e0` | 48.03% | 9,985 cyc | x3.72 | 520 B |
| `lz0_b8` | 43.88% | 4,800 cyc | x1.79 | 384 B |
| | | | | |
| **`L3`** | **57.34%** | **1,119 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 57.29% | 107,791 cyc | x96.3 | 206 B |
| `tamp_b7_w8_e0` | 56.73% | 8,142 cyc | x7.28 | 520 B |
| `lz0_b7` | 52.08% | 3,012 cyc | x2.69 | 256 B |
| | | | | |
| **`L2`** | **56.12%** | **1,149 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 54.63% | 11,329 cyc | x9.86 | 222 B |
| `tamp_b8_w8_e0` | 48.03% | 9,985 cyc | x8.69 | 520 B |
| `lz0_b7` | 52.08% | 3,012 cyc | x2.62 | 256 B |
| | | | | |
| **`L1`** | **62.99%** | **1,352 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 61.44% | 8,368 cyc | x6.19 | 206 B |
| `tamp_b7_w8_e0` | 56.73% | 8,142 cyc | x6.02 | 520 B |
| `lz0_b6` | 61.44% | 2,098 cyc | x1.55 | 192 B |

#### `test.dtb` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **32.47%** | **240,745 cyc** | **-** | **104 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 76,037 cyc | x0.32 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 34,398 cyc | x0.14 | 776 B |
| `lz0_b10` | 30.19% | 16,378 cyc | x0.07 | 1,152 B |
| | | | | |
| **`L8`** | **33.35%** | **249,056 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 30.58% | 76,037 cyc | x0.31 | 702 B |
| `tamp_b12_w9_e0` | 32.08% | 34,398 cyc | x0.14 | 776 B |
| `lz0_b10` | 30.19% | 16,378 cyc | x0.07 | 1,152 B |
| | | | | |
| **`L7`** | **35.40%** | **137,653 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 35.18% | 79,506 cyc | x0.58 | 446 B |
| `tamp_b12_w9_e0` | 32.08% | 34,398 cyc | x0.25 | 776 B |
| `lz0_b10` | 30.19% | 16,378 cyc | x0.12 | 1,152 B |
| | | | | |
| **`L6`** | **40.61%** | **32,486 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 38.45% | 58,102 cyc | x1.79 | 318 B |
| `tamp_b10_w8_e0` | 39.28% | 24,670 cyc | x0.76 | 520 B |
| `lz0_b9` | 35.84% | 12,007 cyc | x0.37 | 640 B |
| | | | | |
| **`L5`** | **44.60%** | **25,501 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 42.38% | 46,143 cyc | x1.81 | 318 B |
| `tamp_b9_w8_e0` | 43.27% | 21,038 cyc | x0.83 | 520 B |
| `lz0_b8` | 43.88% | 9,755 cyc | x0.38 | 384 B |
| | | | | |
| **`L4`** | **48.81%** | **16,730 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 45.76% | 37,672 cyc | x2.25 | 318 B |
| `tamp_b8_w8_e0` | 48.03% | 19,541 cyc | x1.17 | 520 B |
| `lz0_b8` | 43.88% | 9,755 cyc | x0.58 | 384 B |
| | | | | |
| **`L3`** | **57.34%** | **6,693 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w4_l3` | 57.29% | 121,995 cyc | x18.2 | 206 B |
| `tamp_b8_w8_e0` | 48.03% | 19,541 cyc | x2.92 | 520 B |
| `lz0_b7` | 52.08% | 8,225 cyc | x1.23 | 256 B |
| | | | | |
| **`L2`** | **56.12%** | **6,947 cyc** | **-** | **112 B** |
| `heatshrink_b7_i16_w5_l4` | 54.63% | 35,386 cyc | x5.09 | 222 B |
| `tamp_b8_w8_e0` | 48.03% | 19,541 cyc | x2.81 | 520 B |
| `lz0_b7` | 52.08% | 8,225 cyc | x1.18 | 256 B |
| | | | | |
| **`L1`** | **62.99%** | **8,139 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 61.44% | 35,839 cyc | x4.40 | 206 B |
| `tamp_b8_w8_e0` | 48.03% | 19,541 cyc | x2.40 | 520 B |
| `lz0_b6` | 61.44% | 7,704 cyc | x0.95 | 192 B |

</details>

<details>
<summary><strong><code>wled_index.htm</code></strong> (19,395 B)</summary>

![wled_index.htm — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_wled_index.htm.png)

#### `wled_index.htm` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **30.25%** | **39,629 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 745,360 cyc | x18.8 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 596,361 cyc | x15.0 | 8,480 B |
| `lz0_b14` | 29.40% | 185,409 cyc | x4.68 | 16,512 B |
| | | | | |
| **`L8`** | **30.93%** | **8,967 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 745,360 cyc | x83.1 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 596,361 cyc | x66.5 | 8,480 B |
| `lz0_b14` | 29.40% | 185,409 cyc | x20.7 | 16,512 B |
| | | | | |
| **`L7`** | **33.56%** | **4,127 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 745,360 cyc | x181 | 8,386 B |
| `tamp_b14_w11_e1` | 33.19% | 530,150 cyc | x128 | 2,336 B |
| `lz0_b13` | 31.22% | 99,975 cyc | x24.2 | 8,320 B |
| | | | | |
| **`L6`** | **38.71%** | **1,095 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l6` | 38.06% | 731,546 cyc | x668 | 1,214 B |
| `tamp_b12_w9_e1` | 38.59% | 152,784 cyc | x140 | 800 B |
| `lz0_b12` | 34.76% | 57,370 cyc | x52.4 | 4,224 B |
| | | | | |
| **`L5`** | **41.27%** | **688 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l6` | 40.42% | 404,474 cyc | x588 | 702 B |
| `tamp_b13_w9_e0` | 40.08% | 261,084 cyc | x380 | 776 B |
| `lz0_b11` | 38.83% | 29,886 cyc | x43.5 | 2,176 B |
| | | | | |
| **`L4`** | **44.64%** | **573 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 43.89% | 223,427 cyc | x390 | 702 B |
| `tamp_b11_w9_e0` | 43.09% | 79,204 cyc | x138 | 776 B |
| `lz0_b10` | 44.19% | 16,278 cyc | x28.4 | 1,152 B |
| | | | | |
| **`L3`** | **50.60%** | **459 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 50.17% | 249,222 cyc | x543 | 446 B |
| `tamp_b11_w8_e0` | 50.33% | 78,051 cyc | x170 | 520 B |
| `lz0_b10` | 44.19% | 16,278 cyc | x35.5 | 1,152 B |
| | | | | |
| **`L2`** | **68.29%** | **345 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 63.81% | 40,317 cyc | x117 | 318 B |
| `tamp_b8_w8_e0` | 62.88% | 13,426 cyc | x39.0 | 520 B |
| `lz0_b8` | 66.51% | 4,645 cyc | x13.5 | 384 B |
| | | | | |
| **`L1`** | **76.38%** | **294 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 76.05% | 43,898 cyc | x149 | 254 B |
| `tamp_b7_w8_e0` | 75.50% | 8,690 cyc | x29.6 | 520 B |
| `lz0_b8` | 66.51% | 4,645 cyc | x15.8 | 384 B |

#### `wled_index.htm` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **30.25%** | **188,962 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 622,493 cyc | x3.29 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 337,350 cyc | x1.79 | 8,480 B |
| `lz0_b14` | 29.40% | 188,729 cyc | x1.00 | 16,512 B |
| | | | | |
| **`L8`** | **30.93%** | **62,435 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 622,493 cyc | x9.97 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 337,350 cyc | x5.40 | 8,480 B |
| `lz0_b14` | 29.40% | 188,729 cyc | x3.02 | 16,512 B |
| | | | | |
| **`L7`** | **33.56%** | **26,281 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 622,493 cyc | x23.7 | 8,386 B |
| `tamp_b14_w11_e1` | 33.19% | 273,439 cyc | x10.4 | 2,336 B |
| `lz0_b13` | 31.22% | 101,104 cyc | x3.85 | 8,320 B |
| | | | | |
| **`L6`** | **38.71%** | **5,458 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l6` | 38.06% | 617,998 cyc | x113 | 1,214 B |
| `tamp_b12_w9_e1` | 38.59% | 82,035 cyc | x15.0 | 800 B |
| `lz0_b12` | 34.76% | 57,552 cyc | x10.5 | 4,224 B |
| | | | | |
| **`L5`** | **41.27%** | **2,978 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l6` | 40.42% | 349,387 cyc | x117 | 702 B |
| `tamp_b13_w9_e0` | 40.08% | 142,091 cyc | x47.7 | 776 B |
| `lz0_b11` | 38.83% | 30,212 cyc | x10.1 | 2,176 B |
| | | | | |
| **`L4`** | **44.64%** | **2,132 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 43.89% | 190,939 cyc | x89.5 | 702 B |
| `tamp_b11_w9_e0` | 43.09% | 44,655 cyc | x20.9 | 776 B |
| `lz0_b10` | 44.19% | 16,519 cyc | x7.75 | 1,152 B |
| | | | | |
| **`L3`** | **50.60%** | **1,477 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 50.17% | 218,558 cyc | x148 | 446 B |
| `tamp_b11_w8_e0` | 50.33% | 44,383 cyc | x30.1 | 520 B |
| `lz0_b10` | 44.19% | 16,519 cyc | x11.2 | 1,152 B |
| | | | | |
| **`L2`** | **68.29%** | **916 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 63.81% | 39,576 cyc | x43.2 | 318 B |
| `tamp_b8_w8_e0` | 62.88% | 11,239 cyc | x12.3 | 520 B |
| `lz0_b8` | 66.51% | 5,321 cyc | x5.81 | 384 B |
| | | | | |
| **`L1`** | **76.38%** | **800 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 76.05% | 43,932 cyc | x54.9 | 254 B |
| `tamp_b7_w8_e0` | 75.50% | 8,873 cyc | x11.1 | 520 B |
| `lz0_b8` | 66.51% | 5,321 cyc | x6.65 | 384 B |

#### `wled_index.htm` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **30.25%** | **1,144,238 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 635,216 cyc | x0.56 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 313,932 cyc | x0.27 | 8,480 B |
| `lz0_b14` | 29.40% | 192,523 cyc | x0.17 | 16,512 B |
| | | | | |
| **`L8`** | **30.93%** | **398,306 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 635,216 cyc | x1.59 | 8,386 B |
| `tamp_b14_w13_e1` | 32.18%* | 313,932 cyc | x0.79 | 8,480 B |
| `lz0_b14` | 29.40% | 192,523 cyc | x0.48 | 16,512 B |
| | | | | |
| **`L7`** | **33.56%** | **188,157 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 34.16%* | 635,216 cyc | x3.38 | 8,386 B |
| `tamp_b14_w11_e1` | 33.19% | 249,670 cyc | x1.33 | 2,336 B |
| `lz0_b13` | 31.22% | 104,972 cyc | x0.56 | 8,320 B |
| | | | | |
| **`L6`** | **38.71%** | **39,924 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l6` | 38.06% | 633,491 cyc | x15.9 | 1,214 B |
| `tamp_b12_w9_e1` | 38.59% | 80,225 cyc | x2.01 | 800 B |
| `lz0_b12` | 34.76% | 61,766 cyc | x1.55 | 4,224 B |
| | | | | |
| **`L5`** | **41.27%** | **20,267 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l6` | 40.42% | 358,326 cyc | x17.7 | 702 B |
| `tamp_b13_w9_e0` | 40.08% | 131,645 cyc | x6.50 | 776 B |
| `lz0_b11` | 38.83% | 35,071 cyc | x1.73 | 2,176 B |
| | | | | |
| **`L4`** | **44.64%** | **14,078 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 43.89% | 207,701 cyc | x14.8 | 702 B |
| `tamp_b11_w9_e0` | 43.09% | 48,661 cyc | x3.46 | 776 B |
| `lz0_b10` | 44.19% | 21,659 cyc | x1.54 | 1,152 B |
| | | | | |
| **`L3`** | **50.60%** | **9,331 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 50.17% | 238,472 cyc | x25.6 | 446 B |
| `tamp_b11_w8_e0` | 50.33% | 49,161 cyc | x5.27 | 520 B |
| `lz0_b10` | 44.19% | 21,659 cyc | x2.32 | 1,152 B |
| | | | | |
| **`L2`** | **68.29%** | **5,562 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 63.81% | 67,301 cyc | x12.1 | 318 B |
| `tamp_b8_w8_e0` | 62.88% | 22,193 cyc | x3.99 | 520 B |
| `lz0_b8` | 66.51% | 10,545 cyc | x1.90 | 384 B |
| | | | | |
| **`L1`** | **76.38%** | **4,776 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 76.05% | 75,600 cyc | x15.8 | 254 B |
| `tamp_b8_w8_e0` | 62.88% | 22,193 cyc | x4.65 | 520 B |
| `lz0_b8` | 66.51% | 10,545 cyc | x2.21 | 384 B |

</details>

<details>
<summary><strong><code>wled_settings_leds.htm</code></strong> (67,173 B)</summary>

![wled_settings_leds.htm — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_wled_settings_leds.htm.png)

#### `wled_settings_leds.htm` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.55%** | **202,021 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 968,895 cyc | x4.80 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 702,682 cyc | x3.48 | 8,480 B |
| `lz0_b14` | 37.00%* | 289,623 cyc | x1.43 | 16,512 B |
| | | | | |
| **`L8`** | **32.24%** | **14,913 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 968,895 cyc | x65.0 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 702,682 cyc | x47.1 | 8,480 B |
| `lz0_b14` | 37.00%* | 289,623 cyc | x19.4 | 16,512 B |
| | | | | |
| **`L7`** | **35.56%** | **6,672 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 968,895 cyc | x145 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 702,682 cyc | x105 | 8,480 B |
| `lz0_b14` | 37.00%* | 289,623 cyc | x43.4 | 16,512 B |
| | | | | |
| **`L6`** | **41.61%** | **1,266 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 968,895 cyc | x765 | 8,386 B |
| `tamp_b14_w11_e1` | 40.94% | 641,707 cyc | x507 | 2,336 B |
| `lz0_b13` | 39.68% | 147,145 cyc | x116 | 8,320 B |
| | | | | |
| **`L5`** | **46.26%** | **797 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 45.67% | 956,802 cyc | x1,201 | 2,238 B |
| `tamp_b13_w10_e0` | 45.36% | 300,288 cyc | x377 | 1,288 B |
| `lz0_b12` | 43.15% | 74,704 cyc | x93.8 | 4,224 B |
| | | | | |
| **`L4`** | **53.00%** | **576 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 52.13% | 274,595 cyc | x477 | 702 B |
| `tamp_b11_w9_e0` | 50.78% | 83,320 cyc | x145 | 776 B |
| `lz0_b11` | 47.48% | 37,973 cyc | x66.0 | 2,176 B |
| | | | | |
| **`L3`** | **63.87%** | **404 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 61.09% | 76,728 cyc | x190 | 446 B |
| `tamp_b9_w8_e0` | 61.23% | 23,175 cyc | x57.4 | 520 B |
| `lz0_b9` | 62.22% | 9,491 cyc | x23.5 | 640 B |
| | | | | |
| **`L2`** | **79.35%** | **324 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 75.77% | 23,196 cyc | x71.7 | 318 B |
| `tamp_b7_w8_e0` | 79.33% | 8,541 cyc | x26.4 | 520 B |
| `lz0_b8` | 72.47% | 4,650 cyc | x14.4 | 384 B |
| | | | | |
| **`L1`** | **87.52%** | **281 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.72% | 23,784 cyc | x84.7 | 254 B |
| `tamp_b7_w8_e0` | 79.33% | 8,541 cyc | x30.4 | 520 B |
| `lz0_b7` | 83.66% | 2,228 cyc | x7.93 | 256 B |

#### `wled_settings_leds.htm` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.55%** | **1,064,886 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 816,074 cyc | x0.77 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 395,128 cyc | x0.37 | 8,480 B |
| `lz0_b14` | 37.00%* | 288,424 cyc | x0.27 | 16,512 B |
| | | | | |
| **`L8`** | **32.24%** | **113,501 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 816,074 cyc | x7.19 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 395,128 cyc | x3.48 | 8,480 B |
| `lz0_b14` | 37.00%* | 288,424 cyc | x2.54 | 16,512 B |
| | | | | |
| **`L7`** | **35.56%** | **45,193 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 816,074 cyc | x18.1 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 395,128 cyc | x8.74 | 8,480 B |
| `lz0_b14` | 37.00%* | 288,424 cyc | x6.38 | 16,512 B |
| | | | | |
| **`L6`** | **41.61%** | **6,683 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 816,074 cyc | x122 | 8,386 B |
| `tamp_b14_w11_e1` | 40.94% | 338,052 cyc | x50.6 | 2,336 B |
| `lz0_b13` | 39.68% | 146,191 cyc | x21.9 | 8,320 B |
| | | | | |
| **`L5`** | **46.26%** | **3,410 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 45.67% | 810,021 cyc | x238 | 2,238 B |
| `tamp_b13_w10_e0` | 45.36% | 169,178 cyc | x49.6 | 1,288 B |
| `lz0_b12` | 43.15% | 74,634 cyc | x21.9 | 4,224 B |
| | | | | |
| **`L4`** | **53.00%** | **2,134 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 52.13% | 242,826 cyc | x114 | 702 B |
| `tamp_b11_w9_e0` | 50.78% | 49,566 cyc | x23.2 | 776 B |
| `lz0_b11` | 47.48% | 38,282 cyc | x17.9 | 2,176 B |
| | | | | |
| **`L3`** | **63.87%** | **1,207 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 61.09% | 69,851 cyc | x57.9 | 446 B |
| `tamp_b9_w8_e0` | 61.23% | 16,394 cyc | x13.6 | 520 B |
| `lz0_b9` | 62.22% | 10,086 cyc | x8.35 | 640 B |
| | | | | |
| **`L2`** | **79.35%** | **820 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 75.77% | 25,267 cyc | x30.8 | 318 B |
| `tamp_b7_w8_e0` | 79.33% | 8,923 cyc | x10.9 | 520 B |
| `lz0_b8` | 72.47% | 5,287 cyc | x6.45 | 384 B |
| | | | | |
| **`L1`** | **87.52%** | **743 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.72% | 26,224 cyc | x35.3 | 254 B |
| `tamp_b7_w8_e0` | 79.33% | 8,923 cyc | x12.0 | 520 B |
| `lz0_b7` | 83.66% | 2,875 cyc | x3.87 | 256 B |

#### `wled_settings_leds.htm` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **31.55%** | **6,632,724 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 832,576 cyc | x0.13 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 367,857 cyc | x0.06 | 8,480 B |
| `lz0_b14` | 37.00%* | 295,244 cyc | x0.04 | 16,512 B |
| | | | | |
| **`L8`** | **32.24%** | **718,620 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 832,576 cyc | x1.16 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 367,857 cyc | x0.51 | 8,480 B |
| `lz0_b14` | 37.00%* | 295,244 cyc | x0.41 | 16,512 B |
| | | | | |
| **`L7`** | **35.56%** | **304,505 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 832,576 cyc | x2.73 | 8,386 B |
| `tamp_b14_w13_e1` | 39.47%* | 367,857 cyc | x1.21 | 8,480 B |
| `lz0_b14` | 37.00%* | 295,244 cyc | x0.97 | 16,512 B |
| | | | | |
| **`L6`** | **41.61%** | **44,525 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 42.41%* | 832,576 cyc | x18.7 | 8,386 B |
| `tamp_b14_w11_e1` | 40.94% | 310,903 cyc | x6.98 | 2,336 B |
| `lz0_b13` | 39.68% | 152,737 cyc | x3.43 | 8,320 B |
| | | | | |
| **`L5`** | **46.26%** | **21,928 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w11_l6` | 45.67% | 828,994 cyc | x37.8 | 2,238 B |
| `tamp_b13_w10_e0` | 45.36% | 164,364 cyc | x7.50 | 1,288 B |
| `lz0_b12` | 43.15% | 80,164 cyc | x3.66 | 4,224 B |
| | | | | |
| **`L4`** | **53.00%** | **13,220 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 52.13% | 267,380 cyc | x20.2 | 702 B |
| `tamp_b11_w9_e0` | 50.78% | 54,654 cyc | x4.13 | 776 B |
| `lz0_b11` | 47.48% | 44,102 cyc | x3.34 | 2,176 B |
| | | | | |
| **`L3`** | **63.87%** | **6,688 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 61.09% | 97,196 cyc | x14.5 | 446 B |
| `tamp_b9_w8_e0` | 61.23% | 25,807 cyc | x3.86 | 520 B |
| `lz0_b9` | 62.22% | 15,637 cyc | x2.34 | 640 B |
| | | | | |
| **`L2`** | **79.35%** | **4,506 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 75.77% | 57,625 cyc | x12.8 | 318 B |
| `tamp_b8_w8_e0` | 68.50% | 22,888 cyc | x5.08 | 520 B |
| `lz0_b8` | 72.47% | 10,554 cyc | x2.34 | 384 B |
| | | | | |
| **`L1`** | **87.52%** | **4,165 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.72% | 61,030 cyc | x14.7 | 254 B |
| `tamp_b8_w8_e0` | 68.50% | 22,888 cyc | x5.50 | 520 B |
| `lz0_b7` | 83.66% | 7,849 cyc | x1.88 | 256 B |

</details>

<details>
<summary><strong><code>wled_settings_wifi.htm</code></strong> (13,011 B)</summary>

![wled_settings_wifi.htm — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_wled_settings_wifi.htm.png)

#### `wled_settings_wifi.htm` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.68%** | **38,910 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 825,183 cyc | x21.2 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77%* | 593,887 cyc | x15.3 | 8,480 B |
| `lz0_b13` | 39.54% | 125,713 cyc | x3.23 | 8,320 B |
| | | | | |
| **`L8`** | **40.36%** | **8,314 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 825,183 cyc | x99.3 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77% | 593,887 cyc | x71.4 | 8,480 B |
| `lz0_b13` | 39.54% | 125,713 cyc | x15.1 | 8,320 B |
| | | | | |
| **`L7`** | **43.62%** | **4,508 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 43.29% | 821,172 cyc | x182 | 8,386 B |
| `tamp_b13_w10_e1` | 43.54% | 278,316 cyc | x61.7 | 1,312 B |
| `lz0_b13` | 39.54% | 125,713 cyc | x27.9 | 8,320 B |
| | | | | |
| **`L6`** | **49.87%** | **1,033 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 49.78% | 866,588 cyc | x839 | 702 B |
| `tamp_b11_w9_e0` | 49.83% | 79,100 cyc | x76.6 | 776 B |
| `lz0_b11` | 47.74% | 36,317 cyc | x35.2 | 2,176 B |
| | | | | |
| **`L5`** | **54.14%** | **666 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 53.79% | 446,055 cyc | x670 | 446 B |
| `tamp_b11_w8_e0` | 53.38% | 76,539 cyc | x115 | 520 B |
| `lz0_b10` | 52.82% | 18,514 cyc | x27.8 | 1,152 B |
| | | | | |
| **`L4`** | **60.76%** | **478 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 58.00% | 72,557 cyc | x152 | 446 B |
| `tamp_b9_w8_e0` | 59.14% | 22,924 cyc | x48.0 | 520 B |
| `lz0_b10` | 52.82% | 18,514 cyc | x38.7 | 1,152 B |
| | | | | |
| **`L3`** | **71.20%** | **355 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 67.72% | 40,748 cyc | x115 | 318 B |
| `tamp_b8_w8_e0` | 65.51% | 13,333 cyc | x37.6 | 520 B |
| `lz0_b8` | 69.80% | 4,623 cyc | x13.0 | 384 B |
| | | | | |
| **`L2`** | **84.24%** | **282 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 81.78% | 23,457 cyc | x83.2 | 254 B |
| `tamp_b7_w8_e0` | 77.05% | 8,676 cyc | x30.8 | 520 B |
| `lz0_b7` | 82.87% | 2,320 cyc | x8.23 | 256 B |
| | | | | |
| **`L1`** | **92.52%** | **254 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 92.25% | 49,276 cyc | x194 | 222 B |
| `tamp_b6_w8_e0` | 89.15% | 6,312 cyc | x24.8 | 520 B |
| `lz0_b7` | 82.87% | 2,320 cyc | x9.13 | 256 B |

#### `wled_settings_wifi.htm` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.68%** | **187,839 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 690,621 cyc | x3.68 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77%* | 341,864 cyc | x1.82 | 8,480 B |
| `lz0_b13` | 39.54% | 127,315 cyc | x0.68 | 8,320 B |
| | | | | |
| **`L8`** | **40.36%** | **56,820 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 690,621 cyc | x12.2 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77% | 341,864 cyc | x6.02 | 8,480 B |
| `lz0_b13` | 39.54% | 127,315 cyc | x2.24 | 8,320 B |
| | | | | |
| **`L7`** | **43.62%** | **26,080 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 43.29% | 687,112 cyc | x26.3 | 8,386 B |
| `tamp_b13_w10_e1` | 43.54% | 153,827 cyc | x5.90 | 1,312 B |
| `lz0_b13` | 39.54% | 127,315 cyc | x4.88 | 8,320 B |
| | | | | |
| **`L6`** | **49.87%** | **5,346 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 49.78% | 736,960 cyc | x138 | 702 B |
| `tamp_b11_w9_e0` | 49.83% | 48,523 cyc | x9.08 | 776 B |
| `lz0_b11` | 47.74% | 37,184 cyc | x6.96 | 2,176 B |
| | | | | |
| **`L5`** | **54.14%** | **2,752 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 53.79% | 390,013 cyc | x142 | 446 B |
| `tamp_b11_w8_e0` | 53.38% | 46,695 cyc | x17.0 | 520 B |
| `lz0_b10` | 52.82% | 19,260 cyc | x7.00 | 1,152 B |
| | | | | |
| **`L4`** | **60.76%** | **1,545 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 58.00% | 66,587 cyc | x43.1 | 446 B |
| `tamp_b9_w8_e0` | 59.14% | 16,475 cyc | x10.7 | 520 B |
| `lz0_b10` | 52.82% | 19,260 cyc | x12.5 | 1,152 B |
| | | | | |
| **`L3`** | **71.20%** | **954 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 67.72% | 40,903 cyc | x42.9 | 318 B |
| `tamp_b8_w8_e0` | 65.51% | 11,309 cyc | x11.8 | 520 B |
| `lz0_b8` | 69.80% | 5,292 cyc | x5.55 | 384 B |
| | | | | |
| **`L2`** | **84.24%** | **659 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 81.78% | 26,153 cyc | x39.7 | 254 B |
| `tamp_b7_w8_e0` | 77.05% | 8,924 cyc | x13.5 | 520 B |
| `lz0_b7` | 82.87% | 2,973 cyc | x4.51 | 256 B |
| | | | | |
| **`L1`** | **92.52%** | **610 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 92.25% | 50,295 cyc | x82.5 | 222 B |
| `tamp_b6_w8_e0` | 89.15% | 8,189 cyc | x13.4 | 520 B |
| `lz0_b7` | 82.87% | 2,973 cyc | x4.88 | 256 B |

#### `wled_settings_wifi.htm` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **39.68%** | **967,806 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 690,214 cyc | x0.71 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77%* | 314,316 cyc | x0.32 | 8,480 B |
| `lz0_b13` | 39.54% | 131,887 cyc | x0.14 | 8,320 B |
| | | | | |
| **`L8`** | **40.36%** | **308,851 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l4` | 43.27%* | 690,214 cyc | x2.23 | 8,386 B |
| `tamp_b14_w13_e1` | 39.77% | 314,316 cyc | x1.02 | 8,480 B |
| `lz0_b13` | 39.54% | 131,887 cyc | x0.43 | 8,320 B |
| | | | | |
| **`L7`** | **43.62%** | **157,265 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 43.29% | 686,661 cyc | x4.37 | 8,386 B |
| `tamp_b13_w10_e1` | 43.54% | 147,732 cyc | x0.94 | 1,312 B |
| `lz0_b13` | 39.54% | 131,887 cyc | x0.84 | 8,320 B |
| | | | | |
| **`L6`** | **49.87%** | **32,052 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 49.78% | 737,088 cyc | x23.0 | 702 B |
| `tamp_b11_w9_e0` | 49.83% | 53,166 cyc | x1.66 | 776 B |
| `lz0_b11` | 47.74% | 42,809 cyc | x1.34 | 2,176 B |
| | | | | |
| **`L5`** | **54.14%** | **16,941 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w8_l4` | 53.79% | 416,643 cyc | x24.6 | 446 B |
| `tamp_b11_w8_e0` | 53.38% | 51,391 cyc | x3.03 | 520 B |
| `lz0_b10` | 52.82% | 24,656 cyc | x1.46 | 1,152 B |
| | | | | |
| **`L4`** | **60.76%** | **8,661 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 58.00% | 92,031 cyc | x10.6 | 446 B |
| `tamp_b9_w8_e0` | 59.14% | 25,772 cyc | x2.98 | 520 B |
| `lz0_b10` | 52.82% | 24,656 cyc | x2.85 | 1,152 B |
| | | | | |
| **`L3`** | **71.20%** | **5,060 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w7_l4` | 67.72% | 70,959 cyc | x14.0 | 318 B |
| `tamp_b8_w8_e0` | 65.51% | 22,624 cyc | x4.47 | 520 B |
| `lz0_b8` | 69.80% | 10,516 cyc | x2.08 | 384 B |
| | | | | |
| **`L2`** | **84.24%** | **3,432 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 81.78% | 60,532 cyc | x17.6 | 254 B |
| `tamp_b8_w8_e0` | 65.51% | 22,624 cyc | x6.59 | 520 B |
| `lz0_b7` | 82.87% | 8,085 cyc | x2.36 | 256 B |
| | | | | |
| **`L1`** | **92.52%** | **3,264 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w5_l4` | 92.25% | 89,277 cyc | x27.3 | 222 B |
| `tamp_b8_w8_e0` | 65.51% | 22,624 cyc | x6.93 | 520 B |
| `lz0_b7` | 82.87% | 8,085 cyc | x2.48 | 256 B |

</details>

<details>
<summary><strong><code>xargs.1</code></strong> (4,227 B)</summary>

![xargs.1 — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_xargs.1.png)

#### `xargs.1` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **48.92%** | **15,426 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 307,136 cyc | x19.9 | 4,290 B |
| `tamp_b14_w10_e1` | 48.66% | 186,128 cyc | x12.1 | 1,312 B |
| `lz0_b12` | 46.77% | 82,312 cyc | x5.34 | 4,224 B |
| | | | | |
| **`L8`** | **49.68%** | **5,092 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 307,136 cyc | x60.3 | 4,290 B |
| `tamp_b12_w10_e0` | 49.59% | 162,090 cyc | x31.8 | 1,288 B |
| `lz0_b12` | 46.77% | 82,312 cyc | x16.2 | 4,224 B |
| | | | | |
| **`L7`** | **53.66%** | **3,203 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w10_l4` | 53.47% | 286,189 cyc | x89.4 | 1,214 B |
| `tamp_b12_w9_e0` | 53.39% | 157,301 cyc | x49.1 | 776 B |
| `lz0_b11` | 53.06% | 42,759 cyc | x13.3 | 2,176 B |
| | | | | |
| **`L6`** | **61.41%** | **694 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 57.77% | 297,205 cyc | x429 | 702 B |
| `tamp_b10_w8_e0` | 61.25% | 41,495 cyc | x59.8 | 520 B |
| `lz0_b10` | 60.44% | 21,472 cyc | x31.0 | 1,152 B |
| | | | | |
| **`L5`** | **66.12%** | **532 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 64.23% | 296,691 cyc | x558 | 446 B |
| `tamp_b9_w8_e0` | 63.80% | 23,338 cyc | x43.9 | 520 B |
| `lz0_b10` | 60.44% | 21,472 cyc | x40.4 | 1,152 B |
| | | | | |
| **`L4`** | **73.86%** | **402 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 72.34% | 80,266 cyc | x200 | 318 B |
| `tamp_b8_w8_e0` | 69.32% | 13,708 cyc | x34.1 | 520 B |
| `lz0_b9` | 68.82% | 10,690 cyc | x26.6 | 640 B |
| | | | | |
| **`L3`** | **84.81%** | **295 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.70% | 24,009 cyc | x81.5 | 254 B |
| `tamp_b7_w8_e0` | 76.60% | 8,736 cyc | x29.7 | 520 B |
| `lz0_b8` | 78.00% | 5,253 cyc | x17.8 | 384 B |
| | | | | |
| **`L2`** | **100.09%** | **232 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 99.93% | 26,315 cyc | x113 | 206 B |
| `tamp_b5_w8_e0` | 95.48% | 5,103 cyc | x22.0 | 520 B |
| `lz0_b6` | 96.95% | 1,246 cyc | x5.37 | 192 B |
| | | | | |
| **`L1`** | **108.35%** | **216 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 104.21% | 7,616 cyc | x35.3 | 206 B |
| `tamp_b5_w8_e0` | 95.48% | 5,103 cyc | x23.7 | 520 B |
| `lz0_b5` | 107.55% | 674 cyc | x3.12 | 160 B |

#### `xargs.1` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **48.92%** | **70,482 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 268,812 cyc | x3.81 | 4,290 B |
| `tamp_b14_w10_e1` | 48.66% | 108,134 cyc | x1.53 | 1,312 B |
| `lz0_b12` | 46.77% | 83,565 cyc | x1.19 | 4,224 B |
| | | | | |
| **`L8`** | **49.68%** | **30,939 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 268,812 cyc | x8.69 | 4,290 B |
| `tamp_b12_w10_e0` | 49.59% | 98,360 cyc | x3.18 | 1,288 B |
| `lz0_b12` | 46.77% | 83,565 cyc | x2.70 | 4,224 B |
| | | | | |
| **`L7`** | **53.66%** | **17,930 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w10_l4` | 53.47% | 258,500 cyc | x14.4 | 1,214 B |
| `tamp_b12_w9_e0` | 53.39% | 95,640 cyc | x5.33 | 776 B |
| `lz0_b11` | 53.06% | 43,728 cyc | x2.44 | 2,176 B |
| | | | | |
| **`L6`** | **61.41%** | **3,056 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l4` | 57.77% | 270,049 cyc | x88.4 | 702 B |
| `tamp_b10_w8_e0` | 61.25% | 28,187 cyc | x9.22 | 520 B |
| `lz0_b10` | 60.44% | 22,392 cyc | x7.33 | 1,152 B |
| | | | | |
| **`L5`** | **66.12%** | **2,036 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 64.23% | 270,453 cyc | x133 | 446 B |
| `tamp_b9_w8_e0` | 63.80% | 17,197 cyc | x8.45 | 520 B |
| `lz0_b10` | 60.44% | 22,392 cyc | x11.0 | 1,152 B |
| | | | | |
| **`L4`** | **73.86%** | **1,262 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 72.34% | 77,570 cyc | x61.5 | 318 B |
| `tamp_b8_w8_e0` | 69.32% | 11,501 cyc | x9.12 | 520 B |
| `lz0_b9` | 68.82% | 11,460 cyc | x9.08 | 640 B |
| | | | | |
| **`L3`** | **84.81%** | **750 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.70% | 26,312 cyc | x35.1 | 254 B |
| `tamp_b7_w8_e0` | 76.60% | 9,039 cyc | x12.1 | 520 B |
| `lz0_b8` | 78.00% | 6,008 cyc | x8.01 | 384 B |
| | | | | |
| **`L2`** | **100.09%** | **487 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 99.93% | 29,166 cyc | x59.9 | 206 B |
| `tamp_b6_w8_e0` | 85.33% | 8,055 cyc | x16.6 | 520 B |
| `lz0_b6` | 96.95% | 1,885 cyc | x3.87 | 192 B |
| | | | | |
| **`L1`** | **108.35%** | **464 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 104.21% | 12,199 cyc | x26.3 | 206 B |
| `tamp_b6_w8_e0` | 85.33% | 8,055 cyc | x17.4 | 520 B |
| `lz0_b5` | 107.55% | 1,296 cyc | x2.79 | 160 B |

#### `xargs.1` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **48.92%** | **417,165 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 278,483 cyc | x0.67 | 4,290 B |
| `tamp_b14_w10_e1` | 48.66% | 102,526 cyc | x0.25 | 1,312 B |
| `lz0_b12` | 46.77% | 86,710 cyc | x0.21 | 4,224 B |
| | | | | |
| **`L8`** | **49.68%** | **189,344 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w12_l4` | 50.77%* | 278,483 cyc | x1.47 | 4,290 B |
| `tamp_b14_w10_e0` | 49.16% | 96,804 cyc | x0.51 | 1,288 B |
| `lz0_b12` | 46.77% | 86,710 cyc | x0.46 | 4,224 B |
| | | | | |
| **`L7`** | **53.66%** | **111,863 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w10_l4` | 53.04% | 278,831 cyc | x2.49 | 1,214 B |
| `tamp_b14_w9_e0` | 53.09% | 94,635 cyc | x0.85 | 776 B |
| `lz0_b11` | 53.06% | 47,805 cyc | x0.43 | 2,176 B |
| | | | | |
| **`L6`** | **61.41%** | **18,790 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w9_l4` | 57.44% | 292,352 cyc | x15.6 | 702 B |
| `tamp_b10_w8_e0` | 61.25% | 35,821 cyc | x1.91 | 520 B |
| `lz0_b10` | 60.44% | 27,918 cyc | x1.49 | 1,152 B |
| | | | | |
| **`L5`** | **66.12%** | **12,699 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w8_l4` | 63.99% | 293,695 cyc | x23.1 | 446 B |
| `tamp_b9_w8_e0` | 63.80% | 26,799 cyc | x2.11 | 520 B |
| `lz0_b10` | 60.44% | 27,918 cyc | x2.20 | 1,152 B |
| | | | | |
| **`L4`** | **73.86%** | **7,228 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w7_l4` | 72.34% | 108,283 cyc | x15.0 | 318 B |
| `tamp_b8_w8_e0` | 69.32% | 23,508 cyc | x3.25 | 520 B |
| `lz0_b9` | 68.82% | 17,491 cyc | x2.42 | 640 B |
| | | | | |
| **`L3`** | **84.81%** | **4,297 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 83.70% | 61,085 cyc | x14.2 | 254 B |
| `tamp_b8_w8_e0` | 69.32% | 23,508 cyc | x5.47 | 520 B |
| `lz0_b8` | 78.00% | 11,802 cyc | x2.75 | 384 B |
| | | | | |
| **`L2`** | **100.09%** | **2,498 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w4_l3` | 99.93% | 68,831 cyc | x27.6 | 206 B |
| `tamp_b8_w8_e0` | 69.32% | 23,508 cyc | x9.41 | 520 B |
| `lz0_b6` | 96.95% | 7,092 cyc | x2.84 | 192 B |
| | | | | |
| **`L1`** | **108.35%** | **2,439 cyc** | **-** | **112 B** |
| `heatshrink_b6_i16_w4_l3` | 104.21% | 54,162 cyc | x22.2 | 206 B |
| `tamp_b8_w8_e0` | 69.32% | 23,508 cyc | x9.64 | 520 B |
| `lz0_b5` | 107.55% | 6,331 cyc | x2.60 | 160 B |

</details>

<details>
<summary><strong><code>zcu102_arm.dtb</code></strong> (66,838 B)</summary>

![zcu102_arm.dtb — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_zcu102_arm.dtb.png)

#### `zcu102_arm.dtb` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **19.47%** | **140,790 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 675,209 cyc | x4.80 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 627,088 cyc | x4.45 | 8,480 B |
| `lz0_b12` | 19.44% | 43,882 cyc | x0.31 | 4,224 B |
| | | | | |
| **`L8`** | **20.16%** | **25,902 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 675,209 cyc | x26.1 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 627,088 cyc | x24.2 | 8,480 B |
| `lz0_b12` | 19.44% | 43,882 cyc | x1.69 | 4,224 B |
| | | | | |
| **`L7`** | **22.30%** | **6,178 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 675,209 cyc | x109 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87% | 627,088 cyc | x102 | 8,480 B |
| `lz0_b11` | 21.88% | 23,250 cyc | x3.76 | 2,176 B |
| | | | | |
| **`L6`** | **26.77%** | **1,762 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 26.09% | 174,919 cyc | x99.3 | 702 B |
| `tamp_b12_w9_e1` | 25.16% | 147,416 cyc | x83.6 | 800 B |
| `lz0_b10` | 25.58% | 12,465 cyc | x7.07 | 1,152 B |
| | | | | |
| **`L5`** | **30.16%** | **974 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 27.44% | 173,406 cyc | x178 | 702 B |
| `tamp_b13_w8_e1` | 29.99% | 287,832 cyc | x295 | 544 B |
| `lz0_b10` | 25.58% | 12,465 cyc | x12.8 | 1,152 B |
| | | | | |
| **`L4`** | **32.41%** | **778 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 30.95% | 185,122 cyc | x238 | 446 B |
| `tamp_b12_w8_e0` | 32.21% | 141,054 cyc | x181 | 520 B |
| `lz0_b9` | 31.71% | 6,886 cyc | x8.85 | 640 B |
| | | | | |
| **`L3`** | **37.13%** | **548 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 204,097 cyc | x372 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 35,729 cyc | x65.2 | 520 B |
| `lz0_b9` | 31.71% | 6,886 cyc | x12.6 | 640 B |
| | | | | |
| **`L2`** | **36.26%** | **557 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 204,097 cyc | x366 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 35,729 cyc | x64.1 | 520 B |
| `lz0_b9` | 31.71% | 6,886 cyc | x12.4 | 640 B |
| | | | | |
| **`L1`** | **44.26%** | **478 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 43.15% | 15,787 cyc | x33.0 | 318 B |
| `tamp_b8_w8_e0` | 43.84% | 12,181 cyc | x25.5 | 520 B |
| `lz0_b8` | 39.68% | 3,885 cyc | x8.12 | 384 B |

#### `zcu102_arm.dtb` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **19.47%** | **816,411 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 533,977 cyc | x0.65 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 325,965 cyc | x0.40 | 8,480 B |
| `lz0_b12` | 19.44% | 44,493 cyc | x0.05 | 4,224 B |
| | | | | |
| **`L8`** | **20.16%** | **194,207 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 533,977 cyc | x2.75 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 325,965 cyc | x1.68 | 8,480 B |
| `lz0_b12` | 19.44% | 44,493 cyc | x0.23 | 4,224 B |
| | | | | |
| **`L7`** | **22.30%** | **39,888 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 533,977 cyc | x13.4 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87% | 325,965 cyc | x8.17 | 8,480 B |
| `lz0_b11` | 21.88% | 23,697 cyc | x0.59 | 2,176 B |
| | | | | |
| **`L6`** | **26.77%** | **10,643 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 26.09% | 135,806 cyc | x12.8 | 702 B |
| `tamp_b12_w9_e1` | 25.16% | 67,989 cyc | x6.39 | 800 B |
| `lz0_b10` | 25.58% | 12,792 cyc | x1.20 | 1,152 B |
| | | | | |
| **`L5`** | **30.16%** | **4,867 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 27.44% | 134,716 cyc | x27.7 | 702 B |
| `tamp_b13_w8_e1` | 29.99% | 132,946 cyc | x27.3 | 544 B |
| `lz0_b10` | 25.58% | 12,792 cyc | x2.63 | 1,152 B |
| | | | | |
| **`L4`** | **32.41%** | **3,453 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 30.95% | 144,463 cyc | x41.8 | 446 B |
| `tamp_b12_w8_e0` | 32.21% | 68,176 cyc | x19.7 | 520 B |
| `lz0_b9` | 31.71% | 7,365 cyc | x2.13 | 640 B |
| | | | | |
| **`L3`** | **37.13%** | **1,911 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 163,006 cyc | x85.3 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 21,263 cyc | x11.1 | 520 B |
| `lz0_b9` | 31.71% | 7,365 cyc | x3.85 | 640 B |
| | | | | |
| **`L2`** | **36.26%** | **1,929 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 163,006 cyc | x84.5 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 21,263 cyc | x11.0 | 520 B |
| `lz0_b9` | 31.71% | 7,365 cyc | x3.82 | 640 B |
| | | | | |
| **`L1`** | **44.26%** | **1,709 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 43.15% | 16,642 cyc | x9.74 | 318 B |
| `tamp_b8_w8_e0` | 43.84% | 9,718 cyc | x5.69 | 520 B |
| `lz0_b8` | 39.68% | 4,434 cyc | x2.60 | 384 B |

#### `zcu102_arm.dtb` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **19.47%** | **4,701,480 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 513,483 cyc | x0.11 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 286,064 cyc | x0.06 | 8,480 B |
| `lz0_b12` | 19.44% | 49,013 cyc | x0.01 | 4,224 B |
| | | | | |
| **`L8`** | **20.16%** | **1,127,416 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 513,483 cyc | x0.46 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87%* | 286,064 cyc | x0.25 | 8,480 B |
| `lz0_b12` | 19.44% | 49,013 cyc | x0.04 | 4,224 B |
| | | | | |
| **`L7`** | **22.30%** | **261,069 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w13_l6` | 23.79%* | 513,483 cyc | x1.97 | 8,386 B |
| `tamp_b14_w13_e1` | 21.87% | 286,064 cyc | x1.10 | 8,480 B |
| `lz0_b11` | 21.88% | 28,184 cyc | x0.11 | 2,176 B |
| | | | | |
| **`L6`** | **26.77%** | **71,308 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l6` | 26.09% | 149,566 cyc | x2.10 | 702 B |
| `tamp_b12_w9_e1` | 25.16% | 66,017 cyc | x0.93 | 800 B |
| `lz0_b10` | 25.58% | 17,253 cyc | x0.24 | 1,152 B |
| | | | | |
| **`L5`** | **30.16%** | **32,465 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w9_l8` | 27.44% | 148,410 cyc | x4.57 | 702 B |
| `tamp_b13_w8_e1` | 29.99% | 122,898 cyc | x3.79 | 544 B |
| `lz0_b10` | 25.58% | 17,253 cyc | x0.53 | 1,152 B |
| | | | | |
| **`L4`** | **32.41%** | **21,857 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l6` | 30.95% | 162,448 cyc | x7.43 | 446 B |
| `tamp_b12_w8_e0` | 32.21% | 68,003 cyc | x3.11 | 520 B |
| `lz0_b9` | 31.71% | 11,649 cyc | x0.53 | 640 B |
| | | | | |
| **`L3`** | **37.13%** | **12,127 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 183,165 cyc | x15.1 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 26,894 cyc | x2.22 | 520 B |
| `lz0_b9` | 31.71% | 11,649 cyc | x0.96 | 640 B |
| | | | | |
| **`L2`** | **36.26%** | **12,238 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w7_l4` | 35.52% | 183,165 cyc | x15.0 | 318 B |
| `tamp_b10_w8_e0` | 34.63% | 26,894 cyc | x2.20 | 520 B |
| `lz0_b9` | 31.71% | 11,649 cyc | x0.95 | 640 B |
| | | | | |
| **`L1`** | **44.26%** | **10,549 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w7_l4` | 43.15% | 37,376 cyc | x3.54 | 318 B |
| `tamp_b8_w8_e0` | 43.84% | 19,157 cyc | x1.82 | 520 B |
| `lz0_b8` | 39.68% | 9,017 cyc | x0.85 | 384 B |

</details>

<details>
<summary><strong><code>zynq7000s.dtb</code></strong> (15,583 B)</summary>

![zynq7000s.dtb — blaris Levels 1–9 vs. heatshrink, tamp & lz0 Frontiers](bench/plots/readme_zynq7000s.dtb.png)

#### `zynq7000s.dtb` — 4 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.27%** | **36,665 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 783,732 cyc | x21.4 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 720,491 cyc | x19.7 | 16,672 B |
| `lz0_b13` | 28.11% | 110,711 cyc | x3.02 | 8,320 B |
| | | | | |
| **`L8`** | **29.99%** | **10,241 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 783,732 cyc | x76.5 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 720,491 cyc | x70.4 | 16,672 B |
| `lz0_b13` | 28.11% | 110,711 cyc | x10.8 | 8,320 B |
| | | | | |
| **`L7`** | **32.39%** | **5,075 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 783,732 cyc | x154 | 16,578 B |
| `tamp_b14_w11_e1` | 32.25% | 563,637 cyc | x111 | 2,336 B |
| `lz0_b12` | 30.28% | 55,907 cyc | x11.0 | 4,224 B |
| | | | | |
| **`L6`** | **37.05%** | **1,259 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 36.87% | 400,165 cyc | x318 | 702 B |
| `tamp_b12_w9_e1` | 36.49% | 150,205 cyc | x119 | 800 B |
| `lz0_b11` | 33.72% | 28,748 cyc | x22.8 | 2,176 B |
| | | | | |
| **`L5`** | **41.37%** | **843 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 41.00% | 207,570 cyc | x246 | 446 B |
| `tamp_b13_w8_e0` | 41.18% | 270,941 cyc | x321 | 520 B |
| `lz0_b10` | 37.35% | 15,276 cyc | x18.1 | 1,152 B |
| | | | | |
| **`L4`** | **45.33%** | **624 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 43.59% | 60,004 cyc | x96.2 | 446 B |
| `tamp_b10_w8_e0` | 43.93% | 38,809 cyc | x62.2 | 520 B |
| `lz0_b9` | 43.10% | 8,075 cyc | x12.9 | 640 B |
| | | | | |
| **`L3`** | **53.78%** | **461 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 53.27% | 33,057 cyc | x71.7 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 12,844 cyc | x27.9 | 520 B |
| `lz0_b8` | 50.48% | 4,361 cyc | x9.46 | 384 B |
| | | | | |
| **`L2`** | **56.36%** | **438 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 54.88% | 18,167 cyc | x41.5 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 12,844 cyc | x29.3 | 520 B |
| `lz0_b8` | 50.48% | 4,361 cyc | x9.95 | 384 B |
| | | | | |
| **`L1`** | **63.81%** | **377 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 61.83% | 19,314 cyc | x51.3 | 222 B |
| `tamp_b7_w8_e0` | 59.51% | 8,247 cyc | x21.9 | 520 B |
| `lz0_b7` | 57.99% | 2,360 cyc | x6.27 | 256 B |

#### `zynq7000s.dtb` — 32 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.27%** | **197,791 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 663,326 cyc | x3.35 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 439,454 cyc | x2.22 | 16,672 B |
| `lz0_b13` | 28.11% | 110,987 cyc | x0.56 | 8,320 B |
| | | | | |
| **`L8`** | **29.99%** | **75,214 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 663,326 cyc | x8.82 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 439,454 cyc | x5.84 | 16,672 B |
| `lz0_b13` | 28.11% | 110,987 cyc | x1.48 | 8,320 B |
| | | | | |
| **`L7`** | **32.39%** | **33,041 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 663,326 cyc | x20.1 | 16,578 B |
| `tamp_b14_w11_e1` | 32.25% | 286,293 cyc | x8.66 | 2,336 B |
| `lz0_b12` | 30.28% | 56,186 cyc | x1.70 | 4,224 B |
| | | | | |
| **`L6`** | **37.05%** | **6,911 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 36.87% | 328,863 cyc | x47.6 | 702 B |
| `tamp_b12_w9_e1` | 36.49% | 77,410 cyc | x11.2 | 800 B |
| `lz0_b11` | 33.72% | 29,392 cyc | x4.25 | 2,176 B |
| | | | | |
| **`L5`** | **41.37%** | **3,918 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 41.00% | 173,487 cyc | x44.3 | 446 B |
| `tamp_b13_w8_e0` | 41.18% | 139,677 cyc | x35.7 | 520 B |
| `lz0_b10` | 37.35% | 15,832 cyc | x4.04 | 1,152 B |
| | | | | |
| **`L4`** | **45.33%** | **2,513 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 43.59% | 53,541 cyc | x21.3 | 446 B |
| `tamp_b10_w8_e0` | 43.93% | 23,585 cyc | x9.39 | 520 B |
| `lz0_b9` | 43.10% | 8,658 cyc | x3.45 | 640 B |
| | | | | |
| **`L3`** | **53.78%** | **1,493 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 53.27% | 32,076 cyc | x21.5 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 10,269 cyc | x6.88 | 520 B |
| `lz0_b8` | 50.48% | 5,005 cyc | x3.35 | 384 B |
| | | | | |
| **`L2`** | **56.36%** | **1,405 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 54.88% | 19,110 cyc | x13.6 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 10,269 cyc | x7.31 | 520 B |
| `lz0_b8` | 50.48% | 5,005 cyc | x3.56 | 384 B |
| | | | | |
| **`L1`** | **63.81%** | **1,262 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 61.83% | 20,580 cyc | x16.3 | 222 B |
| `tamp_b7_w8_e0` | 59.51% | 8,246 cyc | x6.54 | 520 B |
| `lz0_b7` | 57.99% | 3,039 cyc | x2.41 | 256 B |

#### `zynq7000s.dtb` — 256 B Slices

| Configuration | Ratio | Decompression Cycles | vs. `blaris` | RAM Usage |
| :--- | ---: | ---: | ---: | ---: |
| **`L9`** | **29.27%** | **1,191,078 cyc** | **-** | **104 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 651,454 cyc | x0.55 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 401,759 cyc | x0.34 | 16,672 B |
| `lz0_b13` | 28.11% | 113,439 cyc | x0.10 | 8,320 B |
| | | | | |
| **`L8`** | **29.99%** | **483,560 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 651,454 cyc | x1.35 | 16,578 B |
| `tamp_b14_w14_e1` | 30.96%* | 401,759 cyc | x0.83 | 16,672 B |
| `lz0_b13` | 28.11% | 113,439 cyc | x0.23 | 8,320 B |
| | | | | |
| **`L7`** | **32.39%** | **219,431 cyc** | **-** | **112 B** |
| `heatshrink_b14_i16_w14_l6` | 32.97%* | 651,454 cyc | x2.97 | 16,578 B |
| `tamp_b14_w11_e1` | 32.25% | 249,128 cyc | x1.14 | 2,336 B |
| `lz0_b12` | 30.28% | 60,442 cyc | x0.28 | 4,224 B |
| | | | | |
| **`L6`** | **37.05%** | **47,374 cyc** | **-** | **112 B** |
| `heatshrink_b13_i16_w9_l4` | 36.87% | 345,441 cyc | x7.29 | 702 B |
| `tamp_b12_w9_e1` | 36.49% | 76,047 cyc | x1.61 | 800 B |
| `lz0_b11` | 33.72% | 33,748 cyc | x0.71 | 2,176 B |
| | | | | |
| **`L5`** | **41.37%** | **26,758 cyc** | **-** | **112 B** |
| `heatshrink_b12_i16_w8_l4` | 41.00% | 191,512 cyc | x7.16 | 446 B |
| `tamp_b13_w8_e0` | 41.18% | 131,900 cyc | x4.93 | 520 B |
| `lz0_b10` | 37.35% | 20,672 cyc | x0.77 | 1,152 B |
| | | | | |
| **`L4`** | **45.33%** | **16,086 cyc** | **-** | **112 B** |
| `heatshrink_b10_i16_w8_l4` | 43.59% | 75,736 cyc | x4.71 | 446 B |
| `tamp_b10_w8_e0` | 43.93% | 30,162 cyc | x1.88 | 520 B |
| `lz0_b9` | 43.10% | 13,560 cyc | x0.84 | 640 B |
| | | | | |
| **`L3`** | **53.78%** | **9,056 cyc** | **-** | **112 B** |
| `heatshrink_b9_i16_w6_l4` | 53.27% | 57,094 cyc | x6.30 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 20,633 cyc | x2.28 | 520 B |
| `lz0_b8` | 50.48% | 10,091 cyc | x1.11 | 384 B |
| | | | | |
| **`L2`** | **56.36%** | **8,492 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w6_l4` | 54.88% | 44,217 cyc | x5.21 | 254 B |
| `tamp_b8_w8_e0` | 52.40% | 20,633 cyc | x2.43 | 520 B |
| `lz0_b8` | 50.48% | 10,091 cyc | x1.19 | 384 B |
| | | | | |
| **`L1`** | **63.81%** | **7,866 cyc** | **-** | **112 B** |
| `heatshrink_b8_i16_w5_l4` | 61.83% | 48,155 cyc | x6.12 | 222 B |
| `tamp_b8_w8_e0` | 52.40% | 20,633 cyc | x2.62 | 520 B |
| `lz0_b7` | 57.99% | 8,293 cyc | x1.05 | 256 B |

</details>
