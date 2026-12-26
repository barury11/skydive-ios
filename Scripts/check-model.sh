#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=Examples/CellUseDemo
fw=$(find "$PWD/.build/llama.xcframework" -type d -path '*/macos-*/llama.framework' -print -quit)
test -d "$fw"
fw=$(dirname "$fw")
xcrun clang++ -std=c++17 -F"$fw" -c "$app/LocalLlama.cpp" -o .build/LocalLlama.o
xcrun swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library \
  -import-objc-header "$app/LocalLlama.h" "$app/LocalEngine.swift" "$app/GlideAccount.swift" \
  Sources/CellUse/LocalMatch.swift Scripts/check-model.swift .build/LocalLlama.o -lc++ -F"$fw" -framework llama \
  -Xlinker -rpath -Xlinker "$fw" -o .build/check-model
curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 -o .build/fixture.gguf \
  'https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q8_0.gguf?download=true'
echo "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031  .build/fixture.gguf" | shasum -a 256 -c -
.build/check-model .build/fixture.gguf
