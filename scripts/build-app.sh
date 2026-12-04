#!/bin/sh
# Builds build/Liqviz.app from the command line (the release build): the app, its shaders and audio helper, then
# everything scripts/embed.sh adds (stem separator, model, media adapter, icons).
#
# Signing: LIQVIZ_SIGN_ID overrides the local signing identity. See CONTRIBUTING.md for setup.
# Model: $LIQVIZ_MODEL, default build/stemgenrt-independent.onnx (scripts/fetch-model.sh gets it).
set -e
cd "$(dirname "$0")/.."
APP=build/Liqviz.app
C=$APP/Contents
ID=${LIQVIZ_SIGN_ID:-$(defaults read io.github.trizteX.liqviz LocalSigningIdentity 2>/dev/null || printf '%s' -)}

rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Resources"

echo "• app"
swiftc -O -o "$C/MacOS/Liqviz" Liqviz/Shared/*.swift Liqviz/App/*.swift
cp Liqviz/Info.plist "$C/Info.plist"
echo "• shaders"
xcrun -sdk macosx metal -c Liqviz/App/Shaders.metal -o build/shaders.air
xcrun -sdk macosx metallib build/shaders.air -o "$C/Resources/default.metallib"
rm build/shaders.air
echo "• audio helper"
swiftc -O -o build/liqviz-audio Liqviz/Shared/*.swift Liqviz/AudioHelper/*.swift
echo "• separator, model, adapter, icons"
scripts/embed.sh "$APP" build/liqviz-audio "$ID"
rm build/liqviz-audio
echo "• signing"
codesign --force -s "$ID" "$APP"
codesign --verify --deep --strict "$APP"
echo "built $PWD/$APP ($(du -sh "$APP" | cut -f1), signed: $ID)"
