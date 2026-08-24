#!/bin/sh

set -eu

# SwiftPM links .xctest as a Mach-O bundle on macOS. A standalone Command Line
# Tools install has no xctest host, so relink SwiftPM's object list as a
# temporary executable and let Swift Testing run as the process entry point.
runner_temp_dir=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/edison-clt-test-runner.XXXXXX")

cleanup() {
    /bin/rm -rf -- "$runner_temp_dir"
}
trap cleanup EXIT HUP INT TERM

if [ "$#" -lt 1 ]; then
    echo "CLT test runner: missing SwiftPM test executable path" >&2
    exit 1
fi

swiftpm_test_executable=$1
shift

swiftpm_test_name=$(basename -- "$swiftpm_test_executable")
swiftpm_build_dir=$(CDPATH= cd -- "$(dirname -- "$swiftpm_test_executable")/../../.." && pwd)
swiftpm_object_list="$swiftpm_build_dir/$swiftpm_test_name.product/Objects.LinkFileList"

if [ ! -f "$swiftpm_object_list" ]; then
    echo "CLT test runner: missing SwiftPM object list at $swiftpm_object_list" >&2
    exit 1
fi

clt_frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks

/usr/bin/swiftc \
    "@$swiftpm_object_list" \
    -o "$runner_temp_dir/$swiftpm_test_name" \
    -F "$clt_frameworks" \
    -framework Testing \
    -framework AppKit \
    -framework EventKit \
    -framework IOKit \
    -framework ServiceManagement \
    -framework SwiftUI \
    -Xlinker -no_warn_duplicate_libraries \
    -Xlinker -rpath \
    -Xlinker "$clt_frameworks"

"$runner_temp_dir/$swiftpm_test_name" "$@"
