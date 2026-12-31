#!/bin/bash
# Package a personal AppSync IPA with an ad-hoc signature and app identity.
# No Apple certificate or provisioning profile is needed for this package.
set -euo pipefail

if [ $# -ne 2 ] || [ ! -d "$1" ]; then
    echo "usage: $0 <KOReader.app> <output.ipa>" >&2
    exit 1
fi
app_source="$(cd "$1" && pwd)"
mkdir -p "$(dirname "$2")"
ipa_output="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
if [ -e "${ipa_output}" ]; then
    echo "error: output already exists: ${ipa_output}" >&2
    exit 1
fi
package_dir="$(mktemp -d "${TMPDIR:-/tmp}/koreader-appsync.XXXXXX")"
trap 'rm -rf "${package_dir}"' EXIT
mkdir -p "${package_dir}/Payload"
app="${package_dir}/Payload/KOReader.app"
ditto "${app_source}" "${app}"

# AppSync can synthesize an application identifier from a signed
# entitlement dictionary. Include it explicitly for Filza/installd.
python3 - "${app}/Info.plist" "${package_dir}/entitlements.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

info = plistlib.loads(Path(sys.argv[1]).read_bytes())
bundle_id = info["CFBundleIdentifier"]
if not isinstance(bundle_id, str) or not bundle_id:
    raise SystemExit("missing bundle identifier")
Path(sys.argv[2]).write_bytes(plistlib.dumps({"application-identifier": bundle_id}))
PY
executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${app}/Info.plist")"
test -f "${app}/${executable}"
test -f "${app}/app/reader.lua"
test -d "${app}/LaunchScreen.storyboardc"
# A newer SDK can make native code import libc APIs absent from iOS 12.
# strchrnul must resolve inside the monolithic library, not libSystem.
xcrun nm -u "${app}/app/libs/libkoreader-monolibtic.dylib" > "${package_dir}/native-imports.txt"
if grep -Eq '(^|[[:space:]])_strchrnul([[:space:]]|$)' "${package_dir}/native-imports.txt"; then
    echo 'error: native library imports strchrnul, which is unavailable on iOS 12' >&2
    exit 1
fi
# These native functions are called dynamically by Lua, including during
# framebuffer startup. Check actual dyld exports before signing/distributing.
xcrun dyld_info -exports "${app}/${executable}" > "${package_dir}/exports.txt"
for symbol in ko_ios_get_safe_area_pixels ko_ios_pick_folder_start \
              ko_ios_pick_folder_poll ko_ios_resolve_bookmark; do
    if ! grep -Eq "(^|[[:space:]])_${symbol}([[:space:]]|$)" "${package_dir}/exports.txt"; then
        echo "error: Lua bridge symbol is not exported: ${symbol}" >&2
        exit 1
    fi
done
find "${app}" -type d -name _CodeSignature -prune -exec rm -rf {} +
find "${app}" -type f -name embedded.mobileprovision -delete

# Sign nested Mach-O libraries/modules first, including those outside libs/.
while IFS= read -r -d '' binary; do
    if [ "${binary}" != "${app}/${executable}" ] && file -b "${binary}" | grep -q 'Mach-O'; then
        codesign --force --sign - --timestamp=none "${binary}"
        codesign --verify --strict "${binary}"
    fi
done < <(find "${app}" -type f -print0)
codesign --force --sign - --timestamp=none \
    --entitlements "${package_dir}/entitlements.plist" "${app}"
codesign --verify --strict "${app}"
codesign --display --entitlements :- "${app}" > "${package_dir}/signed-entitlements.plist" 2>/dev/null
python3 - "${app}/Info.plist" "${package_dir}/signed-entitlements.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

info = plistlib.loads(Path(sys.argv[1]).read_bytes())
signed = plistlib.loads(Path(sys.argv[2]).read_bytes())
if signed.get("application-identifier") != info["CFBundleIdentifier"]:
    raise SystemExit("signed application-identifier does not match bundle identifier")
print("AppSync application-identifier:", signed["application-identifier"])
PY
(cd "${package_dir}" && zip -qry "${ipa_output}" Payload)
echo "Packaged AppSync IPA: ${ipa_output}"
