#!/bin/bash
# Register iOS dependency patches without requiring unpublished submodule commits.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
base_dir="${1:-${repo_root}/base}"
for registration_patch in "${repo_root}"/platform/ios/patches/base-*.patch; do
    if git -C "${base_dir}" apply --reverse --check "${registration_patch}" >/dev/null 2>&1; then
        continue
    fi
    git -C "${base_dir}" apply --check "${registration_patch}"
    git -C "${base_dir}" apply "${registration_patch}"
done
