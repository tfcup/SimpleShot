#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: scripts/package.sh [--app PATH] [--output DIRECTORY]

Build a read-only SimpleShot DMG for macOS ARM64. Without --app, a full Xcode
installation is required. Use --app to package a signed SimpleShot.app with
the compiled AppIcon resource. The default output is dist/ and must not already exist.

SIMPLESHOT_VERSION and SIMPLESHOT_BUILD_NUMBER can set and validate the
bundle version and build number.
HELP
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="$repo_root/dist"
layout_file="$repo_root/scripts/dmg-layout.DS_Store"
app_bundle=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 && -n "$2" ]] || fail "--app requires a path."
            app_bundle="${2%/}"
            shift 2
            ;;
        --output)
            [[ $# -ge 2 && -n "$2" ]] || fail "--output requires a directory."
            output_dir="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            fail "Unknown argument: $1"
            ;;
    esac
done

release_version="${SIMPLESHOT_VERSION:-}"
release_build="${SIMPLESHOT_BUILD_NUMBER:-}"
version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
[[ -z "$release_version" || "$release_version" =~ $version_pattern ]] || fail "Expected a MAJOR.MINOR.PATCH version."
[[ -z "$release_build" || "$release_build" =~ ^[1-9][0-9]*$ ]] || fail "Expected a positive build number."
[[ ! -e "$output_dir" && ! -L "$output_dir" ]] || fail "Output already exists: $output_dir. Choose a new --output directory."

temporary_root="${TMPDIR:-/tmp}"
stage_dir="$(mktemp -d "${temporary_root%/}/simpleshot-package.XXXXXX")"
image_name="SimpleShot-macos-arm64.dmg"
mount_dir="$stage_dir/mounted"
image_mounted=false
output_created=false
output_ready=false

cleanup() {
    if $output_created && ! $output_ready; then
        /bin/rm -f -- "$output_dir/$image_name" "$output_dir/SHA256SUMS"
        rmdir -- "$output_dir" || true
    fi
    if $image_mounted && ! diskutil eject "$mount_dir"; then
        printf 'Could not eject the disk image at %s. Temporary files were retained.\n' "$mount_dir" >&2
        return 1
    fi
    /bin/rm -rf -- "$stage_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -z "$app_bundle" ]]; then
    xcodebuild -version >/dev/null 2>&1 ||
        fail "Full Xcode is required. Select it with DEVELOPER_DIR or pass an existing app with --app."
    settings=(ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
    if [[ -n "$release_version" ]]; then settings+=("MARKETING_VERSION=$release_version"); fi
    if [[ -n "$release_build" ]]; then settings+=("CURRENT_PROJECT_VERSION=$release_build"); fi
    xcodebuild -project "$repo_root/SimpleShot.xcodeproj" -scheme SimpleShot \
        -configuration Release -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$stage_dir/DerivedData" "${settings[@]}" build
    app_bundle="$stage_dir/DerivedData/Build/Products/Release/SimpleShot.app"
fi

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"
}

validate_app() {
    local bundle="$1" bundle_version bundle_build icon_file icon_name resources
    [[ -d "$bundle" && "$(basename "$bundle")" == SimpleShot.app ]] || fail "Expected SimpleShot.app: $bundle"
    codesign --verify --strict --verbose=2 "$bundle"
    [[ "$(lipo -archs "$bundle/Contents/MacOS/SimpleShot")" == arm64 ]] || fail "Expected an ARM64-only executable."
    [[ "$(plist_value "$bundle" CFBundleIdentifier)" == local.personal.simpleshot ]] || fail "Unexpected bundle identifier."
    [[ "$(plist_value "$bundle" CFBundleExecutable)" == SimpleShot ]] || fail "Unexpected bundle executable."
    [[ "$(plist_value "$bundle" LSMinimumSystemVersion)" == 26.0 ]] || fail "Unexpected minimum macOS version."
    [[ "$(plist_value "$bundle" LSUIElement)" == true ]] || fail "Expected a menu bar app."
    bundle_version="$(plist_value "$bundle" CFBundleShortVersionString)"
    bundle_build="$(plist_value "$bundle" CFBundleVersion)"
    [[ "$bundle_version" =~ $version_pattern ]] || fail "Invalid bundle version: $bundle_version."
    [[ "$bundle_build" =~ ^[1-9][0-9]*$ ]] || fail "Invalid bundle build number: $bundle_build."
    [[ -z "$release_version" || "$bundle_version" == "$release_version" ]] || fail "Bundle version does not match $release_version."
    [[ -z "$release_build" || "$bundle_build" == "$release_build" ]] || fail "Bundle build does not match $release_build."
    resources="$bundle/Contents/Resources"
    icon_file="$(plist_value "$bundle" CFBundleIconFile 2>/dev/null || true)"
    icon_name="$(plist_value "$bundle" CFBundleIconName 2>/dev/null || true)"
    if [[ "$icon_file" == AppIcon || "$icon_file" == AppIcon.icns ]] && [[ -s "$resources/AppIcon.icns" ]]; then
        :
    elif [[ "$icon_name" != AppIcon || ! -s "$resources/Assets.car" ]]; then
        fail "Expected the compiled macOS AppIcon resource."
    fi
    plutil -lint "$resources/en.lproj/Localizable.strings"
}

validate_app "$app_bundle"
release_version="$(plist_value "$app_bundle" CFBundleShortVersionString)"
release_build="$(plist_value "$app_bundle" CFBundleVersion)"

# Finder reads the saved icon view and positions from the volume root.
mkdir "$stage_dir/payload" "$mount_dir"
ditto "$app_bundle" "$stage_dir/payload/SimpleShot.app"
ln -s /Applications "$stage_dir/payload/Applications"
cp "$layout_file" "$stage_dir/payload/.DS_Store"
hdiutil create -srcfolder "$stage_dir/payload" -volname SimpleShot -fs HFS+ -format UDZO "$stage_dir/$image_name"
hdiutil verify "$stage_dir/$image_name"
hdiutil attach -readonly -nobrowse -mountpoint "$mount_dir" "$stage_dir/$image_name"
image_mounted=true
validate_app "$mount_dir/SimpleShot.app"
[[ -L "$mount_dir/Applications" && "$(readlink "$mount_dir/Applications")" == /Applications ]] ||
    fail "Expected the Applications install shortcut in the disk image."
cmp -s "$layout_file" "$mount_dir/.DS_Store" || fail "Expected the saved Finder layout in the disk image."
diskutil eject "$mount_dir"
image_mounted=false
(
    cd "$stage_dir"
    shasum -a 256 "$image_name" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)

mkdir -p "$(dirname "$output_dir")"
mkdir -- "$output_dir" || fail "Could not reserve a new output directory: $output_dir"
output_created=true
cp "$stage_dir/$image_name" "$stage_dir/SHA256SUMS" "$output_dir/"
output_ready=true
printf 'Packaged SimpleShot %s (%s)\n%s/%s\n%s/SHA256SUMS\n' \
    "$release_version" "$release_build" "$output_dir" "$image_name" "$output_dir"
