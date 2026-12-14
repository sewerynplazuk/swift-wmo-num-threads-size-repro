#!/bin/bash
# Generates the sources and compares `-num-threads 12` with `-num-threads 0` across configurations.
# Prints a Markdown table of total binary section sizes.
#
# Usage: run_all.sh [num_files]
set -euo pipefail

num_files=${1:-60}
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/out"
build="$root/scripts/build.sh"

rm -rf "$out"
mkdir -p "$out"
python3 "$root/scripts/generate.py" "$num_files" "$out/src"

disable_merge=(--swift-flag -Xfrontend --swift-flag -disable-llvm-merge-functions-pass)
disable_outliner_frontend=(--swift-flag -Xllvm --swift-flag -enable-machine-outliner=never)
# With ThinLTO, codegen (and the MachineOutliner) runs in the linker.
disable_outliner_linker=(--link-flag -Xlinker --link-flag -mllvm --link-flag -Xlinker --link-flag -enable-machine-outliner=never)

thin_compile_times=""

measure() {
    local name=$1 lto=$2
    shift 2
    local multi single
    multi=$("$build" "$out/src" 12 "$lto" "$out/build" "$@")
    single=$("$build" "$out/src" 0 "$lto" "$out/build" "$@")
    local multi_bytes=${multi#*section_bytes=}; multi_bytes=${multi_bytes%% *}
    local single_bytes=${single#*section_bytes=}; single_bytes=${single_bytes%% *}
    local multi_objects=${multi#objects=}; multi_objects=${multi_objects%% *}
    local single_objects=${single#objects=}; single_objects=${single_objects%% *}
    python3 -c "
m, s = $multi_bytes, $single_bytes
print(f'| $name | {m:,} ($multi_objects objects) | {s:,} ($single_objects object) | {(s - m) / m * 100:+.1f}% |')
"
    if [ "$name" = "ThinLTO" ]; then
        thin_compile_times="12 threads: ${multi##*compile_seconds=} s, 0 threads: ${single##*compile_seconds=} s"
    fi
}

echo "Swift: $(xcrun swiftc --version 2>&1 | head -1)"
echo "Files: $num_files"
echo
echo "| Configuration | \`-num-threads 12\` | \`-num-threads 0\` | Change |"
echo "|---|---|---|---|"
measure "no LTO" none
measure "ThinLTO" thin
measure "no LTO, MergeFunctions off" none "${disable_merge[@]}"
measure "no LTO, MachineOutliner off" none "${disable_outliner_frontend[@]}"
measure "no LTO, both off" none "${disable_merge[@]}" "${disable_outliner_frontend[@]}"
measure "ThinLTO, both off" thin "${disable_merge[@]}" "${disable_outliner_linker[@]}"
echo
echo "Lib compile wall time with ThinLTO: $thin_compile_times"
