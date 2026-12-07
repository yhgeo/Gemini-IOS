#!/usr/bin/env bash
#
# 构建 GeminiMathFix.dylib（iOS arm64）
#
# 在 macOS + Xcode 上跑：
#   bash Tweak/build.sh
#
# 产物：
#   build/GeminiMathFix.dylib
#   build/latinmodern-math.otf
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/Tweak/Sources"
OUT="$ROOT/build"
mkdir -p "$OUT"

echo "== 1/4 桌面端单元测试（重写引擎） =="
cc -O2 -Wall -Wextra -Wno-unknown-pragmas \
   -o "$OUT/test_repair" \
   "$ROOT/Tweak/Tests/test_repair.c" "$SRC/GMFTexRepair.c"
"$OUT/test_repair" > "$OUT/test_repair.log" || {
  cat "$OUT/test_repair.log"
  echo "!! 重写引擎测试失败"
  exit 1
}
tail -3 "$OUT/test_repair.log"

echo "== 2/4 编译 dylib =="
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
clang \
  -arch arm64 \
  -miphoneos-version-min=16.0 \
  -isysroot "$SDK" \
  -dynamiclib \
  -fobjc-arc \
  -O2 \
  -Wall -Wno-unknown-pragmas \
  -install_name "@executable_path/Frameworks/GeminiMathFix.dylib" \
  -framework Foundation -framework UIKit -framework CoreText -framework CoreGraphics \
  -o "$OUT/GeminiMathFix.dylib" \
  "$SRC/GMFTexRepair.c" \
  "$SRC/GMFMathFix.m" \
  "$SRC/GMFDiagnostics.m"

echo "== 3/4 签名（ad-hoc，巨魔安装时会被 ldid 重签） =="
codesign --force --sign - --timestamp=none "$OUT/GeminiMathFix.dylib"

echo "== 4/4 拷贝字体 =="
cp "$ROOT/Tweak/Resources/latinmodern-math.otf" "$OUT/"

ls -lh "$OUT/GeminiMathFix.dylib" "$OUT/latinmodern-math.otf"
echo "OK"
