#!/bin/zsh

set -euo pipefail

script_dir="${0:A:h}"
source_root="${script_dir:h}"
project_root="${source_root:h:h}"
output_root="$project_root/outputs"
sdk_path="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
build_tmp="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/edison-build.XXXXXX")"
trap '/bin/rm -rf -- "$build_tmp"' EXIT
module_cache="$build_tmp/module-cache"
spm_cache="$build_tmp/spm-cache"
spm_config="$build_tmp/spm-config"
spm_security="$build_tmp/spm-security"
stage_root="$build_tmp/stage"
app_path="$output_root/edison.app"
icon_root="$build_tmp/icon"

export CLANG_MODULE_CACHE_PATH="$module_cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$module_cache"

normalize_bundle_metadata() {
    local bundle="$1"
    /usr/bin/xattr -cr "$bundle" 2>/dev/null || true
    /usr/bin/xattr -d com.apple.FinderInfo "$bundle" 2>/dev/null || true
    /usr/bin/xattr -d com.apple.ResourceFork "$bundle" 2>/dev/null || true
    /usr/bin/xattr -d 'com.apple.fileprovider.fpfs#P' "$bundle" 2>/dev/null || true
}

sign_bundle() {
    local bundle="$1"
    local attempt
    for attempt in {1..5}; do
        normalize_bundle_metadata "$bundle"
        if /usr/bin/codesign --force --deep --sign - "$bundle"; then
            return 0
        fi
    done
    return 1
}

verify_bundle() {
    local bundle="$1"
    local attempt
    for attempt in {1..5}; do
        normalize_bundle_metadata "$bundle"
        if /usr/bin/codesign --verify --deep --strict --verbose=2 "$bundle"; then
            return 0
        fi
    done
    return 1
}

mkdir -p "$module_cache" "$spm_cache" "$spm_config" "$spm_security" "$output_root"

build_args=(
    --package-path "$source_root"
    --configuration release
    --triple arm64-apple-macosx26.0
    --cache-path "$spm_cache"
    --config-path "$spm_config"
    --security-path "$spm_security"
)
/usr/bin/swift build "${build_args[@]}"
bin_dir="$(/usr/bin/swift build "${build_args[@]}" --show-bin-path)"

# SwiftPM can emit a flat bundle or a macOS Contents/Resources hierarchy.
# The standalone app looks up all assets at the root of its resource bundle.
resources="$bin_dir/edison_EdisonApp.bundle"
if [[ -d "$resources/Contents/Resources" ]]; then
    resources="$resources/Contents/Resources"
fi
for asset in "$source_root"/Sources/EdisonApp/Resources/**/*(.); do
    if [[ ! -s "$resources/${asset:t}" ]]; then
        print -u2 "Missing app resource: ${asset:t}"
        exit 1
    fi
done

mkdir -p "$stage_root/edison.app/Contents/MacOS" "$stage_root/edison.app/Contents/Resources"

cp "$bin_dir/edison" \
    "$stage_root/edison.app/Contents/MacOS/edison"
ditto "$resources" \
    "$stage_root/edison.app/Contents/Resources/edison_EdisonApp.bundle"
cp "$source_root/Resources/Info.plist" "$stage_root/edison.app/Contents/Info.plist"

mkdir -p "$icon_root/AppIcon.iconset"
icon_source="$source_root/Resources/AppIcon.png"
if [[ ! -f "$icon_source" ]]; then
    print -u2 "Missing app icon source: $icon_source"
    exit 1
fi
/usr/bin/swiftc \
    -target arm64-apple-macosx26.0 \
    -sdk "$sdk_path" \
    -module-cache-path "$module_cache" \
    -framework AppKit \
    "$source_root/Scripts/generate-icon.swift" \
    -o "$icon_root/generate-icon"
"$icon_root/generate-icon" "$icon_source" "$icon_root/AppIcon-1024.png"

for spec in \
    '16 icon_16x16.png' \
    '32 icon_16x16@2x.png' \
    '32 icon_32x32.png' \
    '64 icon_32x32@2x.png' \
    '128 icon_128x128.png' \
    '256 icon_128x128@2x.png' \
    '256 icon_256x256.png' \
    '512 icon_256x256@2x.png' \
    '512 icon_512x512.png' \
    '1024 icon_512x512@2x.png'; do
    size="${spec%% *}"
    filename="${spec#* }"
    /usr/bin/sips -z "$size" "$size" "$icon_root/AppIcon-1024.png" \
        --out "$icon_root/AppIcon.iconset/$filename" >/dev/null
done
/usr/bin/swiftc \
    -target arm64-apple-macosx26.0 \
    -sdk "$sdk_path" \
    -module-cache-path "$module_cache" \
    "$source_root/Scripts/make-icns.swift" \
    -o "$icon_root/make-icns"
"$icon_root/make-icns" \
    "$stage_root/edison.app/Contents/Resources/AppIcon.icns" \
    "icp4=$icon_root/AppIcon.iconset/icon_16x16.png" \
    "icp5=$icon_root/AppIcon.iconset/icon_32x32.png" \
    "icp6=$icon_root/AppIcon.iconset/icon_32x32@2x.png" \
    "ic07=$icon_root/AppIcon.iconset/icon_128x128.png" \
    "ic08=$icon_root/AppIcon.iconset/icon_256x256.png" \
    "ic09=$icon_root/AppIcon.iconset/icon_512x512.png" \
    "ic10=$icon_root/AppIcon.iconset/icon_512x512@2x.png"

# Cloud-synced working folders can add Finder/FileProvider metadata to files
# copied into the bundle. Normalize and retry around signing and verification.
sign_bundle "$stage_root/edison.app"
verify_bundle "$stage_root/edison.app"

rm -rf "$app_path"
/usr/bin/ditto --norsrc --noextattr --noqtn --noacl \
    "$stage_root/edison.app" "$app_path"
# Some synchronized Documents folders attach Finder metadata to the copied
# bundle. The helper retries until the final copy is signed and verified.
sign_bundle "$app_path"
verify_bundle "$app_path"

echo "$app_path"
