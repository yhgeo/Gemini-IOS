#!/usr/bin/env python3
"""路线一辅助工具：把 IPA 里所有 Info.plist 的 MinimumOSVersion 改低，
便于在巨魔（TrollStore）上安装要求更高系统版本的 App。

用法:
    python patch_ipa.py Gemini.ipa [最低版本，默认 14.0]

输出:
    Gemini-patched.tipa  （直接分享给巨魔商店安装）
"""
import plistlib
import sys
import zipfile


def main() -> None:
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)

    src = sys.argv[1]
    min_ver = sys.argv[2] if len(sys.argv) > 2 else "14.0"
    dst = src.rsplit(".", 1)[0] + "-patched.tipa"

    patched = 0
    with zipfile.ZipFile(src, "r") as zin, \
         zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
        for item in zin.infolist():
            name = item.filename
            # 跳过 macOS 元数据和目录条目
            if name.startswith("__MACOSX") or name.endswith("/"):
                continue
            data = zin.read(name)

            if name.endswith("Info.plist"):
                try:
                    plist = plistlib.loads(data)
                except Exception:
                    zout.writestr(item, data)
                    continue
                if isinstance(plist, dict) and "MinimumOSVersion" in plist:
                    old = plist["MinimumOSVersion"]
                    plist["MinimumOSVersion"] = min_ver
                    data = plistlib.dumps(plist)
                    patched += 1
                    print(f"[patched] {name}: {old} -> {min_ver}")

            zout.writestr(name, data)

    if patched == 0:
        print("警告：没有找到任何含 MinimumOSVersion 的 Info.plist，请检查 IPA 内容。")
    print(f"完成（共改写 {patched} 处）: {dst}")


if __name__ == "__main__":
    main()
