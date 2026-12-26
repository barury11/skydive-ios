#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    https://github.com/ggml-org/llama.cpp/releases/download/b13721/llama-b13721-xcframework.zip -o "$tmp/llama.zip"
echo "3028175c92adbabddf5838077d7ae15b2b970dbab0a6e6fc2aead3c74c92a4cf  $tmp/llama.zip" | shasum -a 256 -c -
ditto -x -k "$tmp/llama.zip" "$tmp/pkg"
framework=$(find "$tmp/pkg" -name llama.xcframework -type d -print -quit)
test -f "$framework/Info.plist"
rm -rf .build/llama.xcframework
mv "$framework" .build/llama.xcframework
