# Multi-threaded WMO and Swift binary size

Swift whole-module optimization with `-num-threads N` produces noticeably larger binaries than single-threaded WMO (`-num-threads 0`). In this reproducer the total section size of the binary (`size -m`) is about 25% smaller with `-num-threads 0`, with or without ThinLTO.

Multi-threaded WMO is the default in [rules_swift](https://github.com/bazelbuild/rules_swift) (`-num-threads 12`). Xcode also uses it by default, through the hidden build setting `SWIFT_USE_PARALLEL_WHOLE_MODULE_OPTIMIZATION = YES`.

## Requirements

- macOS on Apple silicon
- Xcode command line tools
- `python3`

Measured with Xcode 27.1 (27A9275) and Apple Swift 6.4 (swiftlang-6.4.0.34.1) on macOS 26.7.3, on an Apple M5 Pro (18 cores).

## Usage

```sh
./scripts/run_all.sh [num_files]   # default: 60
```

The scripts are:

- `scripts/generate.py` generates a module `Lib` with `num_files` source files, plus a `main.swift` that uses every type so nothing is dead-stripped. Each file contains:
  - a `Codable`/`Hashable` struct with randomised fields;
  - an enum with payloads;
  - a class that uses JSON coding, sorting and dictionaries.

  The random seed is fixed, so the output is deterministic.
- `scripts/build.sh` builds one configuration and prints the measurements. It:
  - compiles with `-Osize -wmo -num-threads <N>`, optionally adding `-lto=llvm-thin`;
  - links with `-dead_strip -Os`;
  - reports the number of `Lib` objects, the binary's total section size (`size -m`) and the wall time of the `Lib` compile, including `-emit-module`.
- `scripts/run_all.sh` runs the matrix below for `-num-threads 12` and `0` and prints a Markdown table.

Build outputs go to `out/`.

## Results

Sizes are the binary's total section size (`size -m`), in bytes, for 60 files. This excludes `__LINKEDIT` (symbol tables, export trie, signature).

| Configuration | `-num-threads 12` | `-num-threads 0` | Change |
|---|---|---|---|
| no LTO | 2,263,264 (60 objects) | 1,710,493 (1 object) | -24.4% |
| ThinLTO | 2,213,632 (60 objects) | 1,659,165 (1 object) | -25.0% |
| no LTO, MergeFunctions off | 2,350,672 (60 objects) | 1,990,581 (1 object) | -15.3% |
| no LTO, MachineOutliner off | 2,383,304 (60 objects) | 2,156,857 (1 object) | -9.5% |
| no LTO, both off | 2,473,812 (60 objects) | 2,435,637 (1 object) | -1.5% |
| ThinLTO, both off | 2,659,608 (60 objects) | 2,624,021 (1 object) | -1.3% |

With ThinLTO, the `Lib` compile takes about 11–12 s with 12 threads and about 14–15 s with 0 threads (wall clock, three runs).

The flags used to turn passes off are:

- MergeFunctions: `-Xfrontend -disable-llvm-merge-functions-pass`.
- MachineOutliner: `-Xllvm -enable-machine-outliner=never`. With ThinLTO, codegen runs in the linker, so the outliner is disabled there instead with `-Xlinker -mllvm -Xlinker -enable-machine-outliner=never`.

## Explanation

With `-wmo -num-threads N`, SIL optimization still covers the whole module. IRGen, however, splits the module into one LLVM module per source file, and each one goes through LLVM optimization and codegen separately. That is why one object (`.o`, or `.bc` with LTO) is emitted per source file.

Two passes that matter a lot at `-Osize` only work inside a single LLVM module:

1. **Swift's LLVM MergeFunctions pass** (`lib/LLVMPasses/LLVMMergeFunctions.cpp` in the Swift repository). It merges functions that are identical or differ only in constants, such as type metadata pointers, into one body plus thunks. Generic specializations, `Codable`/`Hashable` implementations and closures for different types are common candidates. Matching functions in different files of the same module are never merged.
2. **The LLVM MachineOutliner**, which is enabled at `-Osize` on arm64. It moves repeated instruction sequences into `_OUTLINED_FUNCTION_*` functions, but only finds repeats within the module being compiled. Per file, the same sequences are outlined again in every file, and repeats that span files are missed.

ThinLTO does not recover this, because its backends still optimize and compile each `.bc` separately: they import functions for inlining, but don't merge functions or outline across modules.

With both passes disabled, the difference almost disappears (-1.5% / -1.3%). The remainder comes from module-private IRGen helpers emitted again in every per-file module, e.g. `__swift_get_extra_inhabitant_index`, `__swift_store_extra_inhabitant_index`, `type_layout_*`, protocol-descriptor GOT entries and reflection strings.

## Caveats

- The generated code is more uniform than real code, so real-world savings are lower. Modules with many source files benefit most.
- Single-threaded WMO makes the LLVM phase of each module serial, so large modules compile more slowly. In a build that compiles many modules in parallel, the overall impact is expected to be smaller.
