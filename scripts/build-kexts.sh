#!/bin/bash
# Build the open-source kexts of mx350-macos-driver as x86_64 macOS kernel extensions.
# Requires Xcode / Command Line Tools on macOS (or a GitHub Actions macos runner).
#
# Usage: scripts/build-kexts.sh [output_dir]
#   output_dir defaults to ./build
#
# Notes:
#  - PascalGPU is self-contained and is always built.
#  - PG106Accel / NMIntelFB need Apple private IOGraphics headers and the project's
#    pg106_kif.h / nvkms-kapi.h.  If those headers are not present they are skipped
#    instead of failing the whole build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build}"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
KFW="$SDKROOT/System/Library/Frameworks/Kernel.framework"
KFW_V="$KFW/Versions/A"
ARCH="x86_64"
MACOS_MIN="${MACOS_MIN:-12.0}"

COMMON_FLAGS=(
  -arch "$ARCH"
  -mkernel
  -fapple-kext
  -fno-rtti
  -fno-exceptions
  -fno-builtin
  -fno-common
  -fno-strict-aliasing
  -std=gnu++17
  -mmacosx-version-min=$MACOS_MIN
  -nostdinc++
  -isysroot "$SDKROOT"
  -I "$KFW_V/Headers"
  -I "$KFW_V/PrivateHeaders"
  -I "$KFW/Headers"
  -I "$KFW/PrivateHeaders"
  -I "$SDKROOT/System/Library/Frameworks/IOKit.framework/Headers"
  -D__KERNEL__
  -DKERNEL
  -DKEXT
  -Wno-deprecated-declarations
)

LINK_FLAGS=(
  -arch "$ARCH"
  -mkernel
  -nostdlib
  -mmacosx-version-min=$MACOS_MIN
  -Wl,-kext
  -Wl,-no_compact_unwind
  -L "$SDKROOT/usr/lib"
)

mkdir -p "$OUT"

bundle_kext() { # name binary src_dir
  local name="$1" bin="$2" srcdir="$3"
  local k="$OUT/$name.kext"
  rm -rf "$k"
  mkdir -p "$k/Contents/MacOS"
  cp "$srcdir/Info.plist" "$k/Contents/Info.plist"
  if [ -f "$srcdir/Info-virtual.plist" ]; then cp "$srcdir/Info-virtual.plist" "$k/Contents/Info-virtual.plist"; fi
  cp "$bin" "$k/Contents/MacOS/$name"
  chmod 755 "$k/Contents/MacOS/$name"
}

build_pascalgpu() {
  echo "== PascalGPU =="
  local src="$ROOT/kexts/PascalGPU"
  local obj="$OUT/PascalGPU.o"
  xcrun clang++ "${COMMON_FLAGS[@]}" -I "$src" -c "$src/PascalGPU.cpp" -o "$obj"
  xcrun clang++ "${LINK_FLAGS[@]}" -o "$OUT/PascalGPU" "$obj" -lkmod -lcc_kext
  bundle_kext PascalGPU "$OUT/PascalGPU" "$src"
  echo "built $OUT/PascalGPU.kext"
}

build_pg106accel() {
  echo "== PG106Accel =="
  local src="$ROOT/kexts/PG106Accel"
  if [ ! -f "$src/pg106_kif.h" ] && ! find "$ROOT" "$SDKROOT" -name pg106_kif.h -print -quit 2>/dev/null | grep -q .; then
    echo "SKIP PG106Accel: pg106_kif.h / Apple IOAccel* private headers are not in the repository"
    return 0
  fi
  local obj="$OUT/PG106Accel.o"
  xcrun clang++ "${COMMON_FLAGS[@]}" -I "$src" -I "$ROOT/kexts/NMIntelFB" -c "$src/pg106-accel.cpp" -o "$obj"
  xcrun clang++ "${LINK_FLAGS[@]}" -o "$OUT/PG106Accel" "$obj" -lkmod -lcc_kext
  bundle_kext PG106Accel "$OUT/PG106Accel" "$src"
  echo "built $OUT/PG106Accel.kext"
}

build_nmintelfb() {
  echo "== NMIntelFB =="
  local src="$ROOT/kexts/NMIntelFB"
  if [ ! -f "$src/nvkms-kapi.h" ] || [ ! -f "$src/pg106_kif.h" ]; then
    echo "SKIP NMIntelFB: nvkms-kapi.h / pg106_kif.h are not in the repository"
    return 0
  fi
  local obj="$OUT/NMIntelFB.o"
  xcrun clang++ "${COMMON_FLAGS[@]}" -I "$src" -I "$ROOT/kexts/PG106Accel" -c "$src/intelfb.cpp" -o "$obj"
  xcrun clang++ "${LINK_FLAGS[@]}" -o "$OUT/NMIntelFB" "$obj" -lkmod -lcc_kext
  bundle_kext NMIntelFB "$OUT/NMIntelFB" "$src"
  echo "built $OUT/NMIntelFB.kext"
}

echo "SDK: $SDKROOT"
xcrun clang++ --version | head -1
build_pascalgpu
build_pg106accel
build_nmintelfb
echo "DONE"
ls -d "$OUT"/*.kext 2>/dev/null || true
