#!/usr/bin/env bash
#
# 构建 GeminiMathFix.dylib（iOS arm64）
#
# 在 macOS + Xcode 上跑：
#   bash Tweak/build.sh
#
# 产物：
#   build/GeminiMathFix.dylib   （字体已内嵌，单文件即可注入）
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/Tweak/Sources"
OUT="$ROOT/build"
mkdir -p "$OUT"

echo "== 1/5 桌面端单元测试（重写引擎） =="
cc -O2 -Wall -Wextra -Wno-unknown-pragmas \
   -o "$OUT/test_repair" \
   "$ROOT/Tweak/Tests/test_repair.c" "$SRC/GMFTexRepair.c"
"$OUT/test_repair" > "$OUT/test_repair.log" || {
  cat "$OUT/test_repair.log"
  echo "!! 重写引擎测试失败"
  exit 1
}
tail -3 "$OUT/test_repair.log"

echo "== 2/5 生成内嵌字体（dylib 自带，注入时不用再放 otf） =="
python3 "$ROOT/tools/embed_font.py" \
        "$ROOT/Tweak/Resources/latinmodern-math.otf" "$OUT/gmf_font_blob.c"

echo "== 3/5 编译 dylib =="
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
  "$SRC/GMFDiagnostics.m" \
  "$OUT/gmf_font_blob.c"

echo "== 4/5 签名（ad-hoc，巨魔安装时会被 ldid 重签） =="
codesign --force --sign - --timestamp=none "$OUT/GeminiMathFix.dylib"

echo "== 5/5 产物 =="
ls -lh "$OUT/GeminiMathFix.dylib"
echo "内嵌字体字节数：$(wc -c < "$ROOT/Tweak/Resources/latinmodern-math.otf")"
echo "OK"
