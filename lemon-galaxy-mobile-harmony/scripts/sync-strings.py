#!/usr/bin/env python3
"""
生成鸿蒙端的文案资源（entry/src/main/resources/{base,en_US,zh_CN}/element/string.json）。

三端文案保持一致：主体直接取安卓端的 res/values/strings.xml（英文）与 res/values-zh/strings.xml（中文），
名字不变（ArkTS 里 $r('app.string.settings_title')）；鸿蒙独有的文案写在 scripts/strings-harmony.json。
复数（<plurals>）取 other 一项，%d 照常格式化。

用法：python3 scripts/sync-strings.py   （安卓或鸿蒙文案改了之后跑一次，生成的文件入库）
"""
import html
import json
import os
import re
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ANDROID = os.path.join(ROOT, "..", "lemon-galaxy-mobile-android", "app", "src", "main", "res")
OUT = os.path.join(ROOT, "entry", "src", "main", "resources")


def unescape(s: str) -> str:
    s = s.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        s = s[1:-1]
    s = s.replace("\\'", "'").replace('\\"', '"').replace("\\n", "\n").replace("\\t", "\t").replace("\\@", "@").replace("\\?", "?")
    return html.unescape(s)


def text_of(el) -> str:
    # 文案里可能夹 <xliff:g> 之类的标签：取全部文字
    return "".join(el.itertext())


def load_android(path: str) -> dict:
    root = ET.parse(path).getroot()
    out = {}
    for el in root:
        name = el.attrib.get("name")
        if not name or el.attrib.get("translatable") == "false" and el.tag != "string":
            continue
        if el.tag == "string":
            out[name] = unescape(text_of(el))
        elif el.tag == "plurals":
            items = {i.attrib.get("quantity"): unescape(text_of(i)) for i in el}
            out[name] = items.get("other") or next(iter(items.values()), "")
    return out


def write(lang_dir: str, strings: dict):
    d = os.path.join(OUT, lang_dir, "element")
    os.makedirs(d, exist_ok=True)
    data = {"string": [{"name": k, "value": v} for k, v in sorted(strings.items())]}
    with open(os.path.join(d, "string.json"), "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")


def main():
    en = load_android(os.path.join(ANDROID, "values", "strings.xml"))
    zh = load_android(os.path.join(ANDROID, "values-zh", "strings.xml"))
    with open(os.path.join(HERE, "strings-harmony.json"), encoding="utf-8") as f:
        extra = json.load(f)
    for name, v in extra.items():
        en[name] = v["en"]
        zh[name] = v["zh"]
    # 中文缺的用英文补，英文缺的用中文补（不会出现资源找不到）
    for k, v in en.items():
        zh.setdefault(k, v)
    for k, v in zh.items():
        en.setdefault(k, v)
    bad = [k for k in en if not re.fullmatch(r"[A-Za-z0-9_]+", k)]
    if bad:
        raise SystemExit(f"名字不合法：{bad}")
    write("base", en)
    write("en_US", en)
    write("zh_CN", zh)
    print(f"{len(en)} 条文案 -> {OUT}/{{base,en_US,zh_CN}}/element/string.json")
    # 界面里 t('名字') 用到但资源里没有的（取不到时界面会直接显示名字）
    used = set()
    for dirpath, _, files in os.walk(os.path.join(ROOT, "entry", "src", "main", "ets")):
        for f in files:
            if f.endswith(".ets"):
                used |= set(re.findall(r"\bt\('([A-Za-z0-9_]+)'", open(os.path.join(dirpath, f), encoding="utf-8").read()))
    missing = sorted(used - set(en))
    if missing:
        raise SystemExit(f"界面用到但没有的文案：{missing}")


if __name__ == "__main__":
    main()
