#!/usr/bin/env python3
"""把 GeminiMathFix.dylib 注入到已解密的 Gemini IPA 里，产出可直接给巨魔安装的 .tipa。

做法（纯 Python，Windows / macOS / Linux 都能跑，不需要 insert_dylib）：

  1. 找到 Payload/<App>.app 的主二进制
  2. 校验是 thin arm64 Mach-O（本 App 就是）
  3. 在 load commands 末尾的空隙里写一条 LC_LOAD_DYLIB
     —— 主二进制 __TEXT,__text 从 0x4000 开始，load commands 结束于 0x3B10，
        中间 1264 字节全是零填充，写 64 字节的命令不需要搬动任何数据
  4. 把 dylib 与 latinmodern-math.otf 放进 <App>.app/Frameworks/
  5. 重新打包（保留原 zip 条目权限位，否则主二进制会丢可执行位）

用法:
    python tools/inject_ipa.py Gemini_Decrypted.ipa \\
        --dylib build/GeminiMathFix.dylib \\
        --font  Tweak/Resources/latinmodern-math.otf \\
        -o GeminiMathFix.tipa

    可选：--min-os 16.0   顺带把所有 Info.plist 的 MinimumOSVersion 压到 16.0
"""

from __future__ import annotations

import argparse
import os
import plistlib
import struct
import sys
import zipfile

MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC_32 = 0xFEEDFACE
FAT_MAGIC = 0xCAFEBABE
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0xC

DYLIB_INSTALL_PATH = "@executable_path/Frameworks/GeminiMathFix.dylib"


class PatchError(RuntimeError):
    pass


# --------------------------------------------------------------------------- #
# Mach-O


def _segments(data: bytes, lc_off: int, ncmds: int):
    off = lc_off
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmdsize < 8:
            raise PatchError(f"load command size 异常: {cmdsize}")
        yield off, cmd, cmdsize
        off += cmdsize


def _existing_dylibs(data: bytes, lc_off: int, ncmds: int) -> list[str]:
    out = []
    for off, cmd, size in _segments(data, lc_off, ncmds):
        if cmd != LC_LOAD_DYLIB:
            continue
        name_off = struct.unpack_from("<I", data, off + 8)[0]
        raw = data[off + name_off : off + size].split(b"\0")[0]
        out.append(raw.decode("utf-8", "replace"))
    return out


def _first_section_offset(data: bytes, lc_off: int, ncmds: int) -> int:
    """__TEXT 段里第一个 section 的文件偏移 = load commands 之后第一块真实数据。"""
    best = None
    for off, cmd, _size in _segments(data, lc_off, ncmds):
        if cmd != LC_SEGMENT_64:
            continue
        segname = data[off + 8 : off + 24].split(b"\0")[0].decode("utf-8", "replace")
        nsects = struct.unpack_from("<I", data, off + 64)[0]
        if nsects == 0:
            continue
        for i in range(nsects):
            so = off + 72 + i * 80
            _addr, _sz, file_off = struct.unpack_from("<QQI", data, so + 32)
            if file_off == 0:
                continue
            if best is None or file_off < best:
                best = file_off
        if segname == "__TEXT" and best is not None:
            return best
    if best is None:
        raise PatchError("找不到任何 section 文件偏移")
    return best


def patch_macho(data: bytes) -> tuple[bytes, dict]:
    if len(data) < 32:
        raise PatchError("文件太短，不是 Mach-O")

    magic = struct.unpack_from("<I", data, 0)[0]
    if magic == FAT_MAGIC:
        raise PatchError("这是 fat 二进制，本工具只处理 thin arm64（本 App 就是 thin）")
    if magic == MH_MAGIC_32:
        raise PatchError("这是 32 位 Mach-O，本 App 应为 64 位")
    if magic != MH_MAGIC_64:
        raise PatchError(f"未知 magic: {magic:#x}")

    (
        _magic,
        cputype,
        _cpusub,
        _filetype,
        ncmds,
        sizeofcmds,
        _flags,
        _res,
    ) = struct.unpack_from("<IiiIIIII", data, 0)

    if cputype != 0x0100000C:  # CPU_TYPE_ARM64 | CPU_ARCH_ABI64
        raise PatchError(f"不是 arm64（cputype={cputype:#x}）")

    lc_off = 32
    cmds_end = lc_off + sizeofcmds

    existing = _existing_dylibs(data, lc_off, ncmds)
    if DYLIB_INSTALL_PATH in existing:
        return data, {"already": True, "ncmds": ncmds, "sizeofcmds": sizeofcmds}

    first_off = _first_section_offset(data, lc_off, ncmds)
    slack = first_off - cmds_end

    name = DYLIB_INSTALL_PATH.encode("utf-8")
    cmdsize = (24 + len(name) + 1 + 7) & ~7
    if slack < cmdsize:
        raise PatchError(
            f"load commands 之后只剩 {slack} 字节空隙，放不下 {cmdsize} 字节的 LC_LOAD_DYLIB；"
            "需要改用移位式注入（insert_dylib），本工具不自动做"
        )

    cmd = struct.pack("<IIIIII", LC_LOAD_DYLIB, cmdsize, 24, 2, 0x10000, 0x10000)
    cmd += name + b"\0"
    cmd = cmd.ljust(cmdsize, b"\0")

    out = bytearray(data)
    out[cmds_end : cmds_end + cmdsize] = cmd
    struct.pack_into("<I", out, 16, ncmds + 1)          # ncmds
    struct.pack_into("<I", out, 20, sizeofcmds + cmdsize)  # sizeofcmds

    return bytes(out), {
        "already": False,
        "ncmds": ncmds + 1,
        "sizeofcmds": sizeofcmds + cmdsize,
        "slack": slack,
        "cmdsize": cmdsize,
        "cmds_end": cmds_end,
        "first_section": first_off,
    }


# --------------------------------------------------------------------------- #
# zip


def _clone_info(item: zipfile.ZipInfo) -> zipfile.ZipInfo:
    zi = zipfile.ZipInfo(item.filename, date_time=item.date_time)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = item.external_attr
    zi.create_system = item.create_system or 3
    return zi


def _new_info(name: str, mode: int) -> zipfile.ZipInfo:
    zi = zipfile.ZipInfo(name)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = (mode & 0xFFFF) << 16
    zi.create_system = 3
    return zi


def find_app(zin: zipfile.ZipFile) -> tuple[str, str]:
    apps = sorted(
        {
            n.split("/")[1]
            for n in zin.namelist()
            if n.startswith("Payload/") and n.count("/") >= 2 and n.split("/")[1].endswith(".app")
        }
    )
    if not apps:
        raise PatchError("IPA 里没有 Payload/*.app")
    app_dir = f"Payload/{apps[0]}"
    info_path = f"{app_dir}/Info.plist"
    try:
        plist = plistlib.loads(zin.read(info_path))
    except KeyError:
        raise PatchError(f"读不到 {info_path}")
    exe = plist.get("CFBundleExecutable")
    if not exe:
        raise PatchError("Info.plist 里没有 CFBundleExecutable")
    return app_dir, exe


def main() -> int:
    ap = argparse.ArgumentParser(description="把 dylib 注入 Gemini IPA")
    ap.add_argument("ipa")
    ap.add_argument("--dylib", required=True)
    ap.add_argument("--font", default=None)
    ap.add_argument("-o", "--output", default=None)
    ap.add_argument("--min-os", default=None, help="顺带改写 MinimumOSVersion，例如 16.0")
    args = ap.parse_args()

    out_path = args.output or (os.path.splitext(args.ipa)[0] + "-mathfix.tipa")

    with zipfile.ZipFile(args.ipa) as zin:
        app_dir, exe = find_app(zin)
        exe_path = f"{app_dir}/{exe}"
        print(f"[*] App: {app_dir}  可执行文件: {exe}")

        original = zin.read(exe_path)
        patched, info = patch_macho(original)
        print(f"[*] Mach-O: ncmds {info['ncmds']}  sizeofcmds {info['sizeofcmds']}")

        if info.get("already"):
            print("[=] 已经注入过，跳过 load command")
        else:
            print(
                f"[+] 写入 LC_LOAD_DYLIB（{info['cmdsize']} 字节，"
                f"空隙 {info['slack']} 字节，未搬动任何数据）"
            )
            print(f"    load commands 结束 {info['cmds_end']:#x} → 首个 section {info['first_section']:#x}")

        dylib_name = os.path.basename(args.dylib)
        dylib_entry = f"{app_dir}/Frameworks/{dylib_name}"
        font_entry = f"{app_dir}/Frameworks/{os.path.basename(args.font)}" if args.font else None

        patched_plists = 0
        files_enabled = False
        with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                if item.is_dir():
                    continue
                name = item.filename
                if name == dylib_entry or (font_entry and name == font_entry):
                    continue
                data = patched if name == exe_path else zin.read(name)

                # 主 App 的 Info.plist：打开「文件」App 共享，
                # 这样 Documents/ 会出现在 文件 → 我的 iPhone → Gemini 下
                if name == f"{app_dir}/Info.plist":
                    try:
                        pl = plistlib.loads(data)
                        pl["UIFileSharingEnabled"] = True
                        pl["LSSupportsOpeningDocumentsInPlace"] = True
                        data = plistlib.dumps(pl)
                        files_enabled = True
                    except Exception as exc:
                        print(f"[!] Info.plist 改写失败: {exc}")

                if args.min_os and name.endswith("Info.plist"):
                    try:
                        pl = plistlib.loads(data)
                    except Exception:
                        pl = None
                    if isinstance(pl, dict) and "MinimumOSVersion" in pl:
                        pl["MinimumOSVersion"] = args.min_os
                        data = plistlib.dumps(pl)
                        patched_plists += 1

                zout.writestr(_clone_info(item), data)

            with open(args.dylib, "rb") as f:
                zout.writestr(_new_info(dylib_entry, 0o755), f.read())
            print(f"[+] {dylib_entry}")

            if args.font:
                with open(args.font, "rb") as f:
                    zout.writestr(_new_info(font_entry, 0o644), f.read())
                print(f"[+] {font_entry}")

    if files_enabled:
        print("[+] 已开启文件 App 共享：文件 → 我的 iPhone → Gemini 可看到 Documents/")
    else:
        print("[!] 未开启文件 App 共享（Info.plist 里没找到可改的条目）")

    if args.min_os:
        print(f"[+] MinimumOSVersion → {args.min_os}（{patched_plists} 个 Info.plist）")

    # ---- 回读校验 ----
    with zipfile.ZipFile(out_path) as z:
        data = z.read(exe_path)
        ncmds, sizeofcmds = struct.unpack_from("<II", data, 16)
        dylibs = _existing_dylibs(data, 32, ncmds)
        ok = DYLIB_INSTALL_PATH in dylibs
        has_dylib = dylib_entry in z.namelist()
        print("\n== 校验 ==")
        print(f"  ncmds={ncmds} sizeofcmds={sizeofcmds}")
        print(f"  LC_LOAD_DYLIB 命中: {ok}")
        print(f"  bundle 内 dylib: {has_dylib}")
        print(f"  输出: {out_path}  ({os.path.getsize(out_path)/1024/1024:.1f} MB)")

    if not (ok and has_dylib):
        print("!! 校验失败", file=sys.stderr)
        return 1
    print("\n完成。分享给巨魔商店安装即可（会覆盖旧版，登录态保留）。")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except PatchError as e:
        print(f"错误: {e}", file=sys.stderr)
        sys.exit(2)
