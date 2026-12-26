#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip -o "$tmp/whisper.zip"
echo "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c  $tmp/whisper.zip" | shasum -a 256 -c -
ditto -x -k "$tmp/whisper.zip" "$tmp/pkg"
framework=$(find "$tmp/pkg" -name whisper.xcframework -type d -print -quit)
test -f "$framework/Info.plist"
rm -rf .build/whisper.xcframework
mv "$framework" .build/whisper.xcframework
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin?download=true' -o "$tmp/voice.bin"
echo "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898  $tmp/voice.bin" | shasum -a 256 -c -
mv "$tmp/voice.bin" .build/ggml-base-q5_1.bin
