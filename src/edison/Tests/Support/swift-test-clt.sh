#!/bin/sh

set -eu

# Keep CLT-only search paths out of Package.swift so Xcode and CI use the
# Testing framework bundled with their selected toolchain.
support_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
package_root=$(CDPATH= cd -- "$support_dir/../.." && pwd)
clt_frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks

cd "$package_root"
exec /usr/bin/swift test \
    --package-path . \
    --toolset Tests/Support/clt-toolset.json \
    --enable-swift-testing \
    --disable-xctest \
    -Xswiftc -F \
    -Xswiftc "$clt_frameworks" \
    -Xswiftc -Xfrontend \
    -Xswiftc -disable-cross-import-overlays \
    -Xlinker -F \
    -Xlinker "$clt_frameworks" \
    "$@"
