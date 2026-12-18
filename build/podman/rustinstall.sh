#!/usr/bin/env bash
# This must be run outside podman build so the build/podman volume mount to /root contains all home folder changes
set -euo pipefail

# Download to a file before extracting. Streaming wget directly into tar can
# leave tar consuming a truncated response when GitHub interrupts a transfer.
download_and_extract_tar_member() {
    local url="$1"
    local member="$2"
    local strip_components="${3:-0}"
    local archive

    archive="$(mktemp)"
    if ! curl --fail --location --silent --show-error \
        --retry 5 --retry-all-errors --retry-delay 2 \
        --connect-timeout 20 --max-time 600 \
        "$url" --output "$archive"; then
        echo "Failed to download archive: $url" >&2
        rm -f "$archive"
        return 1
    fi

    if [[ ! -s "$archive" ]] || ! gzip -t "$archive"; then
        echo "Downloaded archive is empty or corrupt: $url" >&2
        rm -f "$archive"
        return 1
    fi

    if ! tar -tzf "$archive" --wildcards "$member" >/dev/null; then
        echo "Archive does not contain expected member '$member': $url" >&2
        rm -f "$archive"
        return 1
    fi

    if [[ "$strip_components" == "0" ]]; then
        tar -xzf "$archive" -C "$HOME/.cargo/bin" --wildcards "$member"
    else
        tar -xzf "$archive" -C "$HOME/.cargo/bin" \
            --strip-components="$strip_components" --wildcards "$member"
    fi
    rm -f "$archive"
}

echo "Installing rust..."
curl --fail --location --silent --show-error --retry 5 --retry-all-errors \
    --retry-delay 2 --connect-timeout 20 "https://sh.rustup.rs" \
    | sh -s -- -y --default-toolchain stable --profile minimal

mkdir -p "$HOME/.cargo/bin"

echo "Downloading sccache..."
SCCACHE_URL="https://github.com/mozilla/sccache/releases/download/v0.15.0/sccache-v0.15.0-$(uname -m)-unknown-linux-musl.tar.gz"
download_and_extract_tar_member "$SCCACHE_URL" '*/sccache' 1

echo "Downloading just..."
JUST_URL="https://github.com/casey/just/releases/download/1.50.0/just-1.50.0-$(uname -m)-unknown-linux-musl.tar.gz"
download_and_extract_tar_member "$JUST_URL" 'just'

echo "Downloading cbindgen..."
CBINDGEN_NAME="$( [ "$(uname -m)" = "x86_64" ] && echo "ubuntu22.04" || echo "ubuntu22.04-aarch64" )"
CBINDGEN_URL="https://github.com/mozilla/cbindgen/releases/download/0.29.0/cbindgen-${CBINDGEN_NAME}"
CBINDGEN_TMP="$(mktemp)"
if ! curl --fail --location --silent --show-error \
    --retry 5 --retry-all-errors --retry-delay 2 \
    --connect-timeout 20 --max-time 600 \
    "$CBINDGEN_URL" --output "$CBINDGEN_TMP" || [[ ! -s "$CBINDGEN_TMP" ]]; then
    echo "Failed to download cbindgen: $CBINDGEN_URL" >&2
    rm -f "$CBINDGEN_TMP"
    exit 1
fi
chmod +x "$CBINDGEN_TMP"
mv "$CBINDGEN_TMP" "$HOME/.cargo/bin/cbindgen"
