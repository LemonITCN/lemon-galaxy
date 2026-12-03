#!/usr/bin/env python3
"""
把 Lucide 图标（https://lucide.dev ，ISC 许可）的 SVG 转成 ArkTS 路径字符串（entry/src/main/ets/theme/Lucide.ets），
界面用 components/Icon.ets 的 Shape + Path 画（线描、圆端，可随意换色，与安卓端同一套图标）。

用法：python3 scripts/gen-icons.py <lucide-static 的 icons 目录>
SVG 到形状的换算沿用安卓端 scripts/gen_lucide_icons.py；只生成 NAMES 里列出的图标。
"""
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
spec = importlib.util.spec_from_file_location("lucide", os.path.join(ROOT, "..", "lemon-galaxy-mobile-android", "scripts", "gen_lucide_icons.py"))
lucide = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lucide)

NAMES = """
activity arrow-left arrow-right arrow-up arrow-down check chevron-down chevron-left chevron-right chevron-up circle-alert
circle-check circle-x clipboard command copy corner-down-left cpu delete earth ellipsis external-link eye eye-off
fingerprint folder folder-open globe hand hard-drive house info key-round keyboard languages laptop lock lock-open
log-out monitor monitor-smartphone moon mouse mouse-pointer-2 network package paintbrush palette plus power qr-code
refresh-cw rotate-ccw scan-qr-code search server settings shield shield-check smartphone sparkles square-terminal
star sun sun-moon terminal trash-2 triangle-alert tv user-round wifi x zap camera share option arrow-big-up maximize minimize
""".split()
FILLED = {"server", "folder", "sparkles", "settings", "star", "monitor", "shield", "lock", "house", "user-round"}


def absolute_start(d: str) -> str:
    # 每个 <path> 开头的 m 按绝对坐标算（SVG 规定）；拼成一条路径后要写成 M，否则会接着上一段走
    # （m 后面接着的坐标对是相对 lineto，换成 M 之后要补一个 l）
    d = d.strip()
    if not d.startswith("m"):
        return d
    m = re.match(r"m\s*(%s)[\s,]*(%s)\s*,?\s*" % (lucide.NUM, lucide.NUM), d)
    rest = d[m.end():]
    if rest and not rest[0].isalpha():
        rest = "l" + rest
    return f"M{m.group(1)} {m.group(2)}" + rest


def camel(name: str) -> str:
    parts = name.split("-")
    s = parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])
    return ("i" + s) if s[:1].isdigit() else s


def main():
    src = sys.argv[1]
    lines = [
        "// 本文件由 scripts/gen-icons.py 生成，不要手改。",
        "// 图标来自 Lucide（https://lucide.dev ），ISC 许可：",
        "// Copyright (c) for portions of Lucide are held by Cole Bemis 2013-2022 as part of Feather (MIT).",
        "// All other copyright (c) for Lucide are held by Lucide Contributors 2022.",
        "",
        "/** 24×24 坐标的线描路径；*Fill 是实心版本要填充的闭合部分（与线描一起画）。 */",
        "export class Lucide {",
    ]
    for n in NAMES:
        path = os.path.join(src, n + ".svg")
        if not os.path.exists(path):
            raise SystemExit(f"没有图标 {n}")
        els = lucide.elements(path)
        d = "".join(absolute_start(e[0]) for e in els)
        lines.append(f"  static readonly {camel(n)}: string = '{d}';")
        if n in FILLED:
            fd = "".join(absolute_start(e[0]) for e in els if e[1] or e[2] or n in lucide.FILL_ALL)
            lines.append(f"  static readonly {camel(n)}Fill: string = '{fd}';")
    lines.append("}")
    out = os.path.join(ROOT, "entry", "src", "main", "ets", "theme", "Lucide.ets")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{len(NAMES)} icons -> {out}")


if __name__ == "__main__":
    main()
