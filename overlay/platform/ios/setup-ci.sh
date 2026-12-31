#!/bin/bash
# Install only missing CI tools, using the ARM runner's preinstalled tools
# and binary distributions instead of upgrading Homebrew's Python stack.
set -euo pipefail

: "${RUNNER_TEMP:?GitHub Actions RUNNER_TEMP is required}"
: "${GITHUB_PATH:?GitHub Actions GITHUB_PATH is required}"
if [ "$(uname -m)" != arm64 ]; then
    echo "iOS CI requires the macos-15 ARM runner." >&2
    exit 1
fi

export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_UPGRADE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
brew_prefix="$(brew --prefix)"
for directory in \
    "${brew_prefix}/opt/findutils/libexec/gnubin" \
    "${brew_prefix}/opt/gnu-getopt/bin" \
    "${brew_prefix}/opt/make/libexec/gnubin" \
    "${brew_prefix}/opt/util-linux/bin" \
    "${brew_prefix}/opt/gettext/bin" \
    "${brew_prefix}/opt/libtool/bin"; do
    export PATH="${directory}:${PATH}"
    printf '%s\n' "${directory}" >> "${GITHUB_PATH}"
done

missing_brew=()
need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        missing_brew+=("$2")
    fi
}
need cmake cmake
need ninja ninja
need pkgconf pkgconf
need autoreconf autoconf
need automake automake
need msgfmt gettext
need gln coreutils
need gfind findutils
need nasm nasm
if ! command -v glibtoolize >/dev/null 2>&1 && ! command -v libtoolize >/dev/null 2>&1; then
    missing_brew+=(libtool)
fi
if [ ! -x "${brew_prefix}/opt/gnu-getopt/bin/getopt" ]; then
    missing_brew+=(gnu-getopt)
fi
if [ ! -x "${brew_prefix}/opt/util-linux/bin/flock" ]; then
    missing_brew+=(util-linux)
fi
make_version="$(make --version | head -1)"
if [[ ! "${make_version}" =~ ^GNU\ Make\ [4-9]\. ]]; then
    missing_brew+=(make)
fi
if [ ${#missing_brew[@]} -gt 0 ]; then
    brew install --force-bottle "${missing_brew[@]}"
fi

# Meson is pure Python; installing it in a venv avoids Homebrew's Python,
# OpenSSL and SQLite dependency upgrades and linking conflicts.
if ! command -v meson >/dev/null 2>&1; then
    venv="${RUNNER_TEMP}/koreader-meson"
    python3 -m venv "${venv}"
    "${venv}/bin/python" -m pip install --disable-pip-version-check \
        --only-binary=:all: meson==1.12.1
    export PATH="${venv}/bin:${PATH}"
    printf '%s\n' "${venv}/bin" >> "${GITHUB_PATH}"
fi

# XcodeGen publishes a universal binary, so CI need not compile Swift.
if ! command -v xcodegen >/dev/null 2>&1; then
    tools_dir="${RUNNER_TEMP}/koreader-xcodegen"
    mkdir -p "${tools_dir}/bin"
    archive="${tools_dir}/xcodegen.zip"
    curl --fail --location --retry 2 --connect-timeout 15 --max-time 120 \
        --output "${archive}" \
        https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
    printf '%s  %s\n' \
        85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b \
        "${archive}" | shasum -a 256 --check
    unzip -q "${archive}" -d "${tools_dir}/unpacked"
    install -m 755 "${tools_dir}/unpacked/xcodegen/bin/xcodegen" "${tools_dir}/bin/xcodegen"
    export PATH="${tools_dir}/bin:${PATH}"
    printf '%s\n' "${tools_dir}/bin" >> "${GITHUB_PATH}"
fi

xcodebuild -version
"$(dirname "$0")/check-prereqs.sh"
