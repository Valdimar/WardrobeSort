#!/bin/sh
# Build libs/_wardrobesort.dll: WardrobeSort's glue plus the vendored nui library, one static 32-bit DLL.
#
#   sh plugin/build.sh                      -> libs/_wardrobesort.dll
#   NUI_GXX=<g++> sh plugin/build.sh        pick the compiler (default i686-w64-mingw32-g++)
#   NUI_OUT=<path> sh plugin/build.sh       build somewhere else (the game locks a loaded DLL:
#                                           build elsewhere, //lua unload WardrobeSort, copy over)
set -e
cd "$(dirname "$0")"
GXX="${NUI_GXX:-i686-w64-mingw32-g++}"
OUT="${NUI_OUT:-../libs/_wardrobesort.dll}"
SRC="${NUI_SRC:-nui}"
mkdir -p "$(dirname "$OUT")"
"$GXX" -std=c++17 -O2 -m32 -shared -Wall -Wextra -I"$SRC" \
    WardrobeSortModule.cpp "$SRC"/*.cpp exports.def \
    -o "$OUT" -s -static -static-libgcc -static-libstdc++
echo "built $OUT"
