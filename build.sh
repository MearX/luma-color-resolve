#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/OpenFX"
flags=(-std=c++17 -O3 -arch arm64 -mmacosx-version-min=14.0 -fvisibility=hidden -fvisibility-inlines-hidden "-I$sdk/OpenFX-1.4/include" "-I$sdk/Support/include")
mkdir -p build dist
pids=()
for src in "$sdk"/Support/Library/ofxs{Core,ImageEffect,Interact,Log,MultiThread,Params,Property,PropertyValidation}.cpp Plugin.cpp; do
 obj=build/$(basename "${src%.cpp}").o
 if [[ -f "$src" && ( ! -f "$obj" || "$src" -nt "$obj" || "$src" == Plugin.cpp ) ]]; then
 clang++ "${flags[@]}" -c "$src" -o "$obj" &
 pids+=("$!")
 fi
done
for pid in "${pids[@]}"; do wait "$pid"; done
if [[ "${1:-}" == sdk ]];then exit;fi
bundle=build/LumaColor110.ofx.bundle
mkdir -p "$bundle/Contents/"{Resources,MacOS}
cp Info.plist "$bundle/Contents/"
cp Grade.metal Shared.h "$bundle/Contents/Resources/"
fw=(-framework Foundation -framework Metal -framework Vision -framework CoreVideo -framework CoreGraphics)
clang++ "${flags[@]}" -fobjc-arc -c Color.mm -o build/Color.o
bin="$bundle/Contents/MacOS/LumaColor110.ofx"
clang++ "${flags[@]}" -bundle build/{ofxs*,Plugin,Color}.o "${fw[@]}" -o "$bin"
codesign -fs - "$bundle"
codesign --verify --deep --strict "$bundle"
clang++ "${flags[@]}" Probe.cpp -o build/probe
build/probe "$bin"
clang++ "${flags[@]}" -fobjc-arc Test.mm build/Color.o "${fw[@]}" -o build/test
build/test
ditto -c -k --norsrc --keepParent "$bundle" dist/LumaColor-1.1.0-mac-arm64.zip
