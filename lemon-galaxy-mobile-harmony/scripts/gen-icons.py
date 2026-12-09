#!/usr/bin/env python3
"""
生成 entry/src/main/ets/theme/Lucide.ets：安卓端用到的全部 Lucide 图标（https://lucide.dev ，ISC 许可）
与系统控件字形（安卓 Glyphs），界面用 components/Icon.ets 的 Shape + Path 画（线描、圆端，可随意换色）。

用法：python3 scripts/gen-icons.py
图标清单与路径直接取自安卓端 app/src/main/java/cn/lemonit/galaxy/ui/icons/Lucide.kt 与 Glyph.kt
（安卓那份由 lucide-static 的 SVG 生成），两端同名同形：安卓 Lucide.Trash2 对应鸿蒙 Lucide.trash2，
安卓 Lucide.FolderOpenFill 对应鸿蒙 Lucide.folderOpenFill，安卓 Glyphs.XMark 对应鸿蒙 Glyphs.xMark。
安卓加了图标后重跑本脚本即可。
"""
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ANDROID_ICONS = os.path.join(ROOT, "..", "lemon-galaxy-mobile-android", "app", "src", "main", "java", "cn", "lemonit", "galaxy", "ui", "icons")

NUM = r"-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?"

# 安卓没有实心版、鸿蒙界面要用的（实心部分取闭合图形）
EXTRA_FILLED = {"settings"}

LINE = re.compile(r'val (\w+): ImageVector by lazy \{ GlyphBuilder\.build\("([^"]+)", (.*) \}\s*$')
PART = re.compile(r'P\("([^"]*)"(, true)?\)')


def absolute_start(d: str) -> str:
    # 每段路径开头的 m 按绝对坐标算（SVG 规定）；拼成一条路径后要写成 M，否则会接着上一段走
    # （m 后面接着的坐标对是相对 lineto，换成 M 之后要补一个 l）
    d = d.strip()
    if not d.startswith("m"):
        return d
    m = re.match(r"m\s*(%s)[\s,]*(%s)\s*,?\s*" % (NUM, NUM), d)
    rest = d[m.end():]
    if rest and not rest[0].isalpha():
        rest = "l" + rest
    return f"M{m.group(1)} {m.group(2)}" + rest


def camel(kname: str) -> str:
    return kname[:1].lower() + kname[1:]


def parse_lucide():
    """返回 [(鸿蒙名, 线描路径, 实心路径或 None)]，顺序同安卓。"""
    base = {}
    fills = {}
    order = []
    with open(os.path.join(ANDROID_ICONS, "Lucide.kt"), encoding="utf-8") as f:
        for line in f:
            m = LINE.search(line)
            if not m:
                continue
            kname, name, body = m.groups()
            parts = [(d, bool(t)) for d, t in PART.findall(body)]
            if name.endswith(".fill"):
                fills[name[:-5]] = parts
            else:
                base[name] = (kname, parts)
                order.append(name)
    out = []
    for name in order:
        kname, parts = base[name]
        d = "".join(absolute_start(p) for p, _ in parts)
        fd = None
        if name in fills:
            fd = "".join(absolute_start(p) for p, filled in fills[name] if filled)
        elif name in EXTRA_FILLED:
            fd = "".join(absolute_start(p) for p, _ in parts if p.strip()[-1:] in ("z", "Z"))
        out.append((camel(kname), d, fd))
    return out


GLYPH = re.compile(r'val (\w+): ImageVector by lazy \{\s*heavy\(\s*"[^"]+",\s*([0-9.]+)f,(.*?)\)\s*\}', re.S)


def parse_glyphs():
    """安卓 Glyphs（系统控件用的粗线字形）：返回 [(名, 线宽, 路径, 是否实心)]。"""
    with open(os.path.join(ANDROID_ICONS, "Glyph.kt"), encoding="utf-8") as f:
        src = f.read()
    out = []
    for m in GLYPH.finditer(src):
        kname, width, rest = m.groups()
        paths = re.findall(r'"([^"]+)"', rest)
        filled = "filled = true" in rest
        out.append((camel(kname), float(width), "".join(absolute_start(p) for p in paths), filled))
    return out


def main():
    icons = parse_lucide()
    glyphs = parse_glyphs()
    lines = [
        "// 本文件由 scripts/gen-icons.py 从安卓端 ui/icons/Lucide.kt、Glyph.kt 生成，不要手改。",
        "// 图标来自 Lucide（https://lucide.dev ），ISC 许可：",
        "// Copyright (c) for portions of Lucide are held by Cole Bemis 2013-2022 as part of Feather (MIT).",
        "// All other copyright (c) for Lucide are held by Lucide Contributors 2022.",
        "",
        "/** 24×24 坐标的线描路径（与安卓 Lucide 同名，首字母小写）；*Fill 是实心版本要填充的部分（与线描一起画）。 */",
        "export class Lucide {",
    ]
    for name, d, fd in icons:
        lines.append(f"  static readonly {name}: string = '{d}';")
        if fd is not None:
            lines.append(f"  static readonly {name}Fill: string = '{fd}';")
    lines.append("}")
    lines += [
        "",
        "/**",
        " * 系统控件用的粗线字形（返回、展开、勾、叉、加号等，对应安卓 Glyphs / SF Symbols semibold）。",
        " * 画法：线描的用 Icon({ d: Glyphs.x, weight: Glyphs.xWeight })；实心的（xWeight 为 0）用",
        " * Icon({ d: Glyphs.x, fillD: Glyphs.x, weight: 0 })。",
        " */",
        "export class Glyphs {",
    ]
    for name, width, d, filled in glyphs:
        lines.append(f"  static readonly {name}: string = '{d}';")
        lines.append(f"  static readonly {name}Weight: number = {0 if filled else width};")
    lines.append("}")
    out = os.path.join(ROOT, "entry", "src", "main", "ets", "theme", "Lucide.ets")
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{len(icons)} icons + {len(glyphs)} glyphs -> {out}")


if __name__ == "__main__":
    main()
