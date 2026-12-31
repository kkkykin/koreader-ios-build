#!/bin/bash
# Build the prepared official sources on macOS with Xcode 16.4.
set -euo pipefail

if [ "$(uname -s)" != Darwin ]; then
    echo 'IPA compilation requires macOS and the full Xcode 16.4 installation.' >&2
    exit 1
fi
build_repo="$(cd "$(dirname "$0")/.." && pwd)"
source_dir="${1:-${build_repo}/.work/koreader}"
source_dir="$(cd "${source_dir}" && pwd)"
output_dir="${build_repo}/dist"
build_number="${GITHUB_RUN_NUMBER:-1}"
mkdir -p "${output_dir}"
cd "${source_dir}"
# Keep the native host compiler independent of the iOS deployment environment.
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET
if ! make TARGET=ios IOS_DEPLOYMENT_TARGET=12.0 PARALLEL_JOBS="${PARALLEL_JOBS:-3}" xcodeproj \
    2>&1 | tee "${output_dir}/ios-native-build.log"; then
    awk '/error:|FAILED:|CMake Error/' "${output_dir}/ios-native-build.log"
    exit 1
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 0.0.${build_number}" platform/ios/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build_number}" platform/ios/Info.plist
if ! xcodebuild -project KOReader.xcodeproj -scheme KOReader \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath build/ios \
    IPHONEOS_DEPLOYMENT_TARGET=12.0 TARGETED_DEVICE_FAMILY=1,2 \
    KO_IOS_BASE_PREBUILT=1 \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
    build 2>&1 | tee "${output_dir}/ios-app-build.log"; then
    awk '/error:|BUILD FAILED/' "${output_dir}/ios-app-build.log"
    exit 1
fi
app="${source_dir}/build/ios/Build/Products/Release-iphoneos/KOReader.app"
manifest="${source_dir}/../$(basename "${source_dir}")-manifest.json"
revision="$(python3 - "${manifest}" <<'PY'
import json
import sys
from pathlib import Path
print(json.loads(Path(sys.argv[1]).read_text())["koreader"]["version"])
PY
)"
printf '%s\n' "${revision}" > "${app}/app/git-rev"
bash platform/ios/package-appsync-ipa.sh "${app}" \
    "${output_dir}/KOReader-ios12-arm64-appsync.ipa"
cp "${manifest}" "${output_dir}/source-manifest.json"
