#!/bin/bash
# Builds the generated sources in one configuration and prints its measurements.
#
# Usage: build.sh <src_dir> <num_threads> <none|thin> <out_dir> [--swift-flag F]... [--link-flag F]...
# Output: objects=<Lib object count> section_bytes=<binary section size total> compile_seconds=<Lib compile wall time>
set -euo pipefail

if [ $# -lt 4 ]; then
    echo "usage: build.sh <src_dir> <num_threads> <none|thin> <out_dir> [--swift-flag F]... [--link-flag F]..." >&2
    exit 1
fi

src_dir=$(cd "$1" && pwd)
num_threads=$2
lto=$3
out_dir=$4
shift 4

swift_flags=()
link_flags=()
while [ $# -gt 0 ]; do
    case $1 in
        --swift-flag | --link-flag)
            if [ $# -lt 2 ]; then echo "missing value for $1" >&2; exit 1; fi
            if [ "$1" = --swift-flag ]; then swift_flags+=("$2"); else link_flags+=("$2"); fi
            shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

case $lto in
    none) lto_flags=() ;;
    thin) lto_flags=(-lto=llvm-thin) ;;
    *) echo "LTO mode must be 'none' or 'thin'" >&2; exit 1 ;;
esac

rm -rf "$out_dir"
mkdir -p "$out_dir/lib" "$out_dir/main"
out_dir=$(cd "$out_dir" && pwd)

target_flags=(-target arm64-apple-macosx14.0 -sdk "$(xcrun --show-sdk-path --sdk macosx)")
compile_flags=("${target_flags[@]}" -Osize -wmo -num-threads "$num_threads" ${lto_flags[@]+"${lto_flags[@]}"} ${swift_flags[@]+"${swift_flags[@]}"})

# Object files are written to the working directory: one per source file (.o, or .bc with LTO)
# for multi-threaded WMO, or a single one for the module with `-num-threads 0`.
start=$(python3 -c 'import time; print(time.time())')
(cd "$out_dir/lib" && xcrun swiftc "${compile_flags[@]}" -parse-as-library -module-name Lib \
    -emit-module -emit-module-path "$out_dir/Lib.swiftmodule" -c "$src_dir"/Lib/*.swift)
end=$(python3 -c 'import time; print(time.time())')

(cd "$out_dir/main" && xcrun swiftc "${compile_flags[@]}" -module-name main -I "$out_dir" -c "$src_dir/main.swift")

objects=()
while IFS= read -r object; do objects+=("$object"); done < <(find "$out_dir/lib" "$out_dir/main" -type f \( -name '*.o' -o -name '*.bc' \) | sort)

xcrun swiftc "${target_flags[@]}" ${lto_flags[@]+"${lto_flags[@]}"} "${objects[@]}" -o "$out_dir/app" \
    -Xlinker -dead_strip -Xlinker -Os ${link_flags[@]+"${link_flags[@]}"}

lib_objects=$(find "$out_dir/lib" -type f \( -name '*.o' -o -name '*.bc' \) | wc -l | tr -d ' ')
section_bytes=$(xcrun size -m "$out_dir/app" | awk '/Section / { total += $NF } END { print total }')
compile_seconds=$(python3 -c "print(f'{$end - $start:.1f}')")

echo "objects=$lib_objects section_bytes=$section_bytes compile_seconds=$compile_seconds"
