#!/bin/bash
# Build AlbaRecomp for iOS from a patched source tree (see README.md).
#   ALBA_ROOT=~/alba-ios ./build_ios.sh
# ALBA_ROOT needs src/{runtime,gen,include,vulkan}, deps/sdl-ios/libSDL2.a and deps/mvk (MoltenVK's ios-arm64).
set -euo pipefail
ROOT=${ALBA_ROOT:?set ALBA_ROOT to the folder holding src/}
SRC=$ROOT/src
BUILD=$ROOT/build
OBJ=$BUILD/obj
APP=$BUILD/Paddra.app
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
TARGET="-target arm64-apple-ios17.0"
MVK=$(ls -d $ROOT/deps/mvk/MoltenVK/MoltenVK/static/MoltenVK.xcframework/ios-arm64 2>/dev/null || ls -d $ROOT/deps/mvk/MoltenVK.xcframework/ios-arm64)
SDL=$ROOT/deps/sdl-ios/libSDL2.a
JOBS=$(sysctl -n hw.ncpu)

CF="-O1 -w -ffast-math -fno-associative-math -fno-reciprocal-math -fsigned-zeros -fno-finite-math-only -ffp-contract=off -isysroot $SDK $TARGET -DXRC_IOS -DXRC_NO_MOVIES -DXRC_FRAME_LIMIT=60 -I$SRC/include -I$SRC/runtime -I$SRC/vulkan/include -fno-stack-protector"

mkdir -p "$OBJ" "$APP"

compile() {
	local s=$1 o=$2 extra=${3:-}
	[ -f "$o" ] && [ "$o" -nt "$s" ] && return 0
	clang $CF -DXRC_VULKAN $extra -c "$s" -o "$o"
}
export -f compile
export CF OBJ SRC

echo "== pages"
ls $SRC/gen/src/page_*.c | xargs -P $JOBS -I{} bash -c 'compile "$1" "'"$OBJ"'/$(basename "$1" .c).o"' _ {}

echo "== table and overrides"
compile $SRC/gen/xrc_table.c $OBJ/xrc_table.o
compile $SRC/gen/match/match_table.c $OBJ/match_table.o
for f in $SRC/gen/src/overrides/*.c; do compile "$f" "$OBJ/ovr_$(basename "$f" .c).o"; done

echo "== runtime"
for f in $SRC/runtime/*.c; do
	b=$(basename "$f" .c)
	case $b in
	xrc_rt) compile "$f" "$OBJ/rt_$b.o" "-Dmain=xrc_game_main" ;;
	*) compile "$f" "$OBJ/rt_$b.o" ;;
	esac
done
compile "$SRC/runtime/xrc_ios.m" "$OBJ/rt_xrc_ios.o" "-fobjc-arc"

echo "== link"
{ for o in $OBJ/page_*.o $OBJ/xrc_table.o $OBJ/match_table.o $OBJ/ovr_*.o $OBJ/rt_*.o; do printf '"%s"\n' "$o"; done; } > "$OBJ/objs.rsp"
clang $TARGET -isysroot $SDK -o "$APP/AlbaRecomp" @"$OBJ/objs.rsp" \
	"$MVK/libMoltenVK.a" "$SDL" -lc++ \
	-framework UIKit -framework Foundation -framework QuartzCore -framework Metal -framework CoreGraphics -framework IOSurface \
	-framework GameController -framework CoreMotion -framework CoreHaptics -framework CoreBluetooth -framework AVFoundation \
	-framework AudioToolbox -framework CoreAudio -framework CoreVideo -framework CoreMedia -framework OpenGLES \
	-framework Security -framework ImageIO -framework UniformTypeIdentifiers

echo "== bundle"
cp "$ROOT/ios/Info.plist" "$APP/Info.plist"
cp "$ROOT/ios/AlbaRecomp.cfg" "$APP/AlbaRecomp.cfg"
printf 'APPL????' > "$APP/PkgInfo"
echo "built $APP"
