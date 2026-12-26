#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=Examples/CellUseDemo
fw=$(find "$PWD/.build/whisper.xcframework" -type d -path '*/macos-*/whisper.framework' -print -quit)
test -d "$fw"
fw=$(dirname "$fw")
xcrun clang++ -std=c++17 -I"$app" -F"$fw" "$app/LocalWhisper.cpp" Scripts/check-voice.cpp \
  -framework whisper -Wl,-rpath,"$fw" -o .build/check-voice
if say -v '?' | grep -q 'pl_PL' && say -v Zosia -o .build/voice.aiff 'Otwórz zegar a potem kliknij alarm'; then
    afconvert -f WAVE -d LEF32@16000 -c 1 .build/voice.aiff .build/voice.wav
    python3 -c 'from pathlib import Path; b=Path(".build/voice.wav").read_bytes(); Path(".build/voice.pcm").write_bytes(b[b.index(b"data")+8:]+bytes(32000))'
    .build/check-voice .build/voice.pcm
else
    .build/check-voice
fi
