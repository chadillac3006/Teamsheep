#!/bin/sh
# Fetches RNNoise (Xiph's noise removal) for the app: the release is downloaded, checked against its SHA-256 and the
# sources the app uses are copied to App/Native/rnnoise. The repository holds none of RNNoise's code or its several-megabyte
# model (see THIRD-PARTY.md); run this once before building the app in Xcode. CI and the release build run it too.
set -eu
VERSION=0.2
SHA256=90fce4b00b9ff24c08dbfe31b82ffd43bae383d85c5535676d28b0a2b11c0d37
URL="https://github.com/xiph/rnnoise/releases/download/v$VERSION/rnnoise-$VERSION.tar.gz"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$HERE/App/Native/rnnoise"
if [ -f "$DEST/.version" ] && [ "$(cat "$DEST/.version")" = "$VERSION" ]; then echo "RNNoise $VERSION already in place"; exit 0; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o "$TMP/rnnoise.tar.gz" "$URL"
if command -v sha256sum >/dev/null 2>&1; then GOT="$(sha256sum "$TMP/rnnoise.tar.gz" | cut -d' ' -f1)"; else GOT="$(shasum -a 256 "$TMP/rnnoise.tar.gz" | cut -d' ' -f1)"; fi
[ "$GOT" = "$SHA256" ] || { echo "RNNoise download doesn't match its checksum ($GOT)"; exit 1; }
tar -xzf "$TMP/rnnoise.tar.gz" -C "$TMP"
SRC="$TMP/rnnoise-$VERSION"
rm -rf "$DEST"; mkdir -p "$DEST/src" "$DEST/include"
# What RNNoise's own Makefile.am builds, without the x86-only files
for f in denoise rnn pitch kiss_fft celt_lpc nnet nnet_default parse_lpcnet_weights rnnoise_data rnnoise_tables; do cp "$SRC/src/$f.c" "$DEST/src/"; done
cp "$SRC"/src/*.h "$DEST/src/"
# vec.h includes this one for every architecture
mkdir -p "$DEST/src/x86" && cp "$SRC/src/x86/x86_arch_macros.h" "$DEST/src/x86/"
cp "$SRC/include/rnnoise.h" "$DEST/include/"
cp "$SRC/COPYING" "$DEST/COPYING"
echo "$VERSION" > "$DEST/.version"
echo "RNNoise $VERSION ready in App/Native/rnnoise"
