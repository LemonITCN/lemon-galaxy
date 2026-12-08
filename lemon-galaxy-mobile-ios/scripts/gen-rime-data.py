#!/usr/bin/env python3
"""生成内置输入法的 Rime 数据：Sources/GalaxyIme/Rime/

  方案（本仓库自己写，MIT）：
    lemon_pinyin        全拼（带简拼）
    lemon_dp_<布局>      双拼：ziranma 自然码、flypy 小鹤、mspy 微软、sogou 搜狗、abc 智能ABC、pyjj 拼音加加
    lemon_t9            九宫格（2～9 数字键）
  双拼不用官方 rime-double-pinyin（GPL-3）：每种布局只是「声母 / 韵母 / 零声母 → 键」的公开对照表，
  这里按表逐个音节展开成拼写规则（xform/^音节$/编码/）。

  词库与基础配置（LGPL-3，原样随包，附许可证）：
    rime-luna-pinyin 的 luna_pinyin.dict.yaml，rime-essay 的 essay.txt（预编时用），rime-prelude 的 punctuation / symbols / key_bindings
  简体输出用 OpenCC 的 t2s（Apache-2.0）。

  预编：用 scripts/build-librime.sh 编出的 Mac 本机 rime_deployer 把词库编成 build/*.bin，
  App 里直接用预编好的（手机上不用再花几十秒部署）。

  scripts/gen-rime-data.py [--verify]   --verify：拿官方 / 雾凇的双拼方案逐音节核对编码（只核对，不搬）
"""
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
IOS = os.path.dirname(HERE)
ROOT = os.path.dirname(IOS)
SRC = os.path.join(ROOT, "target", "ime-src")
HOST = os.path.join(ROOT, "target", "ime-build", "host")
OUT = os.path.join(IOS, "Sources", "GalaxyIme", "Rime")

DATA_REPOS = {
    # 名字: (仓库, 固定提交)
    "luna": ("rime/rime-luna-pinyin", "master"),
    "essay": ("rime/rime-essay", "master"),
    "prelude": ("rime/rime-prelude", "master"),
}

# ---------------------------------------------------------------------------
# 音节拆分

INITIALS = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w"]


def split(syl):
    for i in INITIALS:
        if syl.startswith(i) and len(syl) > len(i):
            return i, syl[len(i):]
    return "", syl


# ---------------------------------------------------------------------------
# 双拼布局表
#   sm：翘舌声母 zh ch sh 的键（其余声母就是本身的字母）
#   ym：韵母 → 键（单字母韵母 a o e i u v 不在表里时就是本身）；ü 一律写 v
#   zero：零声母音节 → 两键（不在表里时报错，免得漏掉）

def _ym(pairs):
    out = {}
    for keys, finals in pairs:
        for f in finals.split():
            out[f] = keys
    return out


LAYOUTS = {
    "ziranma": {
        "name": "自然码双拼",
        "sm": {"zh": "v", "ch": "i", "sh": "u"},
        "ym": _ym([
            ("q", "iu"), ("w", "ia ua"), ("r", "uan van"), ("t", "ue ve"), ("y", "ing uai"),
            ("o", "uo"), ("p", "un vn"), ("s", "ong iong"), ("d", "iang uang"), ("f", "en"),
            ("g", "eng"), ("h", "ang"), ("j", "an"), ("k", "ao"), ("l", "ai"), ("z", "ei"),
            ("x", "ie"), ("c", "iao"), ("v", "ui v"), ("b", "ou"), ("n", "in"), ("m", "ian"),
        ]),
        "zero": "literal",
    },
    "flypy": {
        "name": "小鹤双拼",
        "sm": {"zh": "v", "ch": "i", "sh": "u"},
        "ym": _ym([
            ("q", "iu"), ("w", "ei"), ("r", "uan van"), ("t", "ue ve"), ("y", "un vn"),
            ("o", "uo"), ("p", "ie"), ("s", "ong iong"), ("d", "ai"), ("f", "en"), ("g", "eng"),
            ("h", "ang"), ("j", "an"), ("k", "ing uai"), ("l", "iang uang"), ("z", "ou"),
            ("x", "ia ua"), ("c", "ao"), ("v", "ui v"), ("b", "in"), ("n", "iao"), ("m", "ian"),
        ]),
        "zero": "literal",
    },
    "mspy": {
        "name": "微软双拼",
        "sm": {"zh": "v", "ch": "i", "sh": "u"},
        "ym": _ym([
            ("q", "iu"), ("w", "ia ua"), ("r", "uan van er"), ("t", "ue"), ("y", "uai v"),
            ("o", "uo"), ("p", "un vn"), ("s", "ong iong"), ("d", "iang uang"), ("f", "en"),
            ("g", "eng"), ("h", "ang"), ("j", "an"), ("k", "ao"), ("l", "ai"), (";", "ing"),
            ("z", "ei"), ("x", "ie"), ("c", "iao"), ("v", "ui ve"), ("b", "ou"), ("n", "in"),
            ("m", "ian"),
        ]),
        "zero": "o",
    },
    "sogou": {
        "name": "搜狗双拼",
        "sm": {"zh": "v", "ch": "i", "sh": "u"},
        "ym": _ym([
            ("q", "iu"), ("w", "ia ua"), ("r", "uan van er"), ("t", "ue ve"), ("y", "uai v"),
            ("o", "uo"), ("p", "un vn"), ("s", "ong iong"), ("d", "iang uang"), ("f", "en"),
            ("g", "eng"), ("h", "ang"), ("j", "an"), ("k", "ao"), ("l", "ai"), (";", "ing"),
            ("z", "ei"), ("x", "ie"), ("c", "iao"), ("v", "ui"), ("b", "ou"), ("n", "in"),
            ("m", "ian"),
        ]),
        "zero": "o",
    },
    "abc": {
        "name": "智能ABC双拼",
        "sm": {"zh": "a", "ch": "e", "sh": "v"},
        "ym": _ym([
            ("q", "ei"), ("w", "ian"), ("r", "iu er"), ("t", "iang uang"), ("y", "ing"),
            ("o", "uo"), ("p", "uan van"), ("s", "ong iong"), ("d", "ia ua"), ("f", "en"),
            ("g", "eng"), ("h", "ang"), ("j", "an"), ("k", "ao"), ("l", "ai"), ("z", "iao"),
            ("x", "ie"), ("c", "in uai"), ("v", "v"), ("b", "ou"), ("n", "un vn"),
            ("m", "ue ui ve"),
        ]),
        "zero": "o",
    },
    "pyjj": {
        "name": "拼音加加双拼",
        "sm": {"zh": "v", "ch": "u", "sh": "i"},
        "ym": _ym([
            ("q", "er ing"), ("w", "ei"), ("r", "en"), ("t", "eng"), ("y", "ong iong"),
            ("o", "uo"), ("p", "ou"), ("s", "ai"), ("d", "ao"), ("f", "an"), ("g", "ang"),
            ("h", "iang uang"), ("j", "ian"), ("k", "iao"), ("l", "in"), ("z", "un vn"),
            ("x", "uai ue ve"), ("c", "uan van"), ("v", "ui v"), ("b", "ia ua"), ("n", "iu"),
            ("m", "ie"),
        ]),
        "zero": "first",
    },
}

ZERO_SYLLABLES = ["a", "ai", "an", "ang", "ao", "e", "ei", "en", "eng", "er", "o", "ou"]


def final_key(layout, final):
    ym = layout["ym"]
    if final in ym:
        return ym[final]
    if len(final) == 1 and final in "aoeiuv":
        return final
    raise KeyError(final)


def zero_code(layout, syl):
    """零声母音节：
    literal  单韵母双击（aa ee oo），两个字母的照写（ai an ao ei en er ou），三个字母的取首字母 + 韵母键（ang→ah eng→eg）
    o        o 当声母键 + 韵母键（微软 / 搜狗 / 智能ABC）
    first    首字母 + 韵母键（拼音加加）"""
    mode = layout["zero"]
    if mode == "literal":
        if len(syl) == 1:
            return syl + syl
        if len(syl) == 2:
            return syl
        return syl[0] + final_key(layout, syl)
    if mode == "o":
        return "o" + final_key(layout, syl)
    if mode == "first":
        return syl[0] + final_key(layout, syl)
    raise ValueError(mode)


def dp_codes(layout, syl):
    """一个音节的双拼编码（主编码 + 额外接受的写法）；叹词音节（eh hm ng 等）双拼不覆盖，返回空"""
    if syl in ZERO_SYLLABLES:
        return [zero_code(layout, syl)]
    ini, fin = split(syl)
    if fin == "van" and ini not in "jqxy":
        return []  # lvan/nvan 非标准音节，官方双拼方案也不覆盖
    if not ini or (fin not in layout["ym"] and not (len(fin) == 1 and fin in "aoeiuv")
                   and not (ini in "jqxy" and fin.startswith("u"))):
        return []
    k1 = layout["sm"].get(ini, ini)
    # j q x y 后的 u 是 ü：u ue uan un 的键按 ü 的那个（表里 ue/ve、uan/van、un/vn 同键时一样）
    f = fin
    if ini in "jqxy" and fin.startswith("u"):
        f = "v" + fin[1:]
        if f not in layout["ym"] and f != "v":
            f = fin
    codes = [k1 + final_key(layout, f)]
    # ju qu xu yu 也接受直接按 u
    if ini in "jqxy" and fin == "u":
        alt = k1 + "u"
        if alt not in codes:
            codes.append(alt)
    return codes


# ---------------------------------------------------------------------------
# 九宫格

T9 = {c: d for d, cs in {"2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz"}.items() for c in cs}


def t9(s):
    return "".join(T9[c] for c in s)


# ---------------------------------------------------------------------------
# 生成

ENGINE = """engine:
  processors:
    - recognizer
    - key_binder
    - speller
    - punctuator
    - selector
    - navigator
    - express_editor
  segmentors:
    - matcher
    - abc_segmentor
    - punct_segmentor
    - fallback_segmentor
  translators:
    - punct_translator
    - script_translator
  filters:
    - simplifier@zh_hans
    - uniquifier

switches:
  - name: ascii_mode
    reset: 0
  - name: zh_hans
    reset: 1
  - name: ascii_punct
    reset: 0

zh_hans:
  option_name: zh_hans
  opencc_config: t2s.json
  tips: none

punctuator:
  import_preset: symbols

key_binder:
  import_preset: default

recognizer:
  import_preset: default
"""


def schema(schema_id, name, alphabet, delimiter, algebra, extra=""):
    lines = [
        "# 由 scripts/gen-rime-data.py 生成，不要手改",
        "schema:",
        f"  schema_id: {schema_id}",
        f"  name: {name}",
        '  version: "1"',
        "  author:",
        "    - LemonGalaxy",
        "",
        ENGINE,
        "speller:",
        f'  alphabet: "{alphabet}"',
        f'  delimiter: "{delimiter}"',
        "  algebra:",
    ]
    lines += [f"    - {rule}" for rule in algebra]
    lines += [
        "",
        "translator:",
        "  dictionary: luna_pinyin",
        f"  prism: {schema_id}",
        "  enable_user_dict: true",
        extra,
    ]
    return "\n".join(lines) + "\n"


def syllables():
    syl = set()
    body = False
    with open(os.path.join(SRC, "data", "luna", "luna_pinyin.dict.yaml"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("..."):
                body = True
                continue
            if not body or line.startswith("#") or not line.strip():
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2:
                syl.update(parts[1].split(" "))
    return sorted(syl)


def gen_pinyin():
    algebra = [
        # 简拼：首字母、zh ch sh
        "abbrev/^([a-z]).+$/$1/",
        "abbrev/^([zcs]h).+$/$1/",
        # ü 也能用 v 以外的常见写法
        "derive/^([nl])ve$/$1ue/",
    ]
    return schema("lemon_pinyin", "全拼", "zyxwvutsrqponmlkjihgfedcba", " '", algebra,
                  "  preedit_format:\n    - xform/([nl])v/$1ü/\n")


def gen_dp(key, layout, sylls):
    algebra = []
    for s in sylls:
        codes = dp_codes(layout, s)
        if not codes:
            algebra.append(f"erase/^{s}$/")
            continue
        algebra.append(f"xform/^{s}$/{codes[0]}/" if len(codes) == 1 else f"derive/^{s}$/{codes[1]}/")
        if len(codes) > 1:
            algebra.append(f"xform/^{s}$/{codes[0]}/")
    alphabet = "zyxwvutsrqponmlkjihgfedcba" + (";" if any(";" in c for s in sylls for c in dp_codes(layout, s)) else "")
    return schema(f"lemon_dp_{key}", layout["name"], alphabet, " '", algebra)


def gen_t9(sylls):
    algebra = [
        # 简拼：首字母、zh ch sh，再整体换成数字
        "abbrev/^([a-z]).+$/$1/",
        "abbrev/^([zcs]h).+$/$1/",
        "xlit/abcdefghijklmnopqrstuvwxyz/22233344455566677778889999/",
    ]
    return schema("lemon_t9", "九宫格", "23456789", " '", algebra)


DEFAULT = """# 由 scripts/gen-rime-data.py 生成，不要手改
config_version: "1"
schema_list:
  - schema: lemon_pinyin
  - schema: lemon_t9
{dp}
menu:
  page_size: 9
punctuator:
  full_shape:
    __include: punctuation:/full_shape
  half_shape:
    __include: punctuation:/half_shape
key_binder:
  bindings: []
recognizer:
  patterns:
    punct: '^/([0-9]0?|[A-Za-z]+)$'
"""


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def main():
    sylls = syllables()
    if os.path.exists(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    write(os.path.join(OUT, "lemon_pinyin.schema.yaml"), gen_pinyin())
    write(os.path.join(OUT, "lemon_t9.schema.yaml"), gen_t9(sylls))
    for key, layout in LAYOUTS.items():
        write(os.path.join(OUT, f"lemon_dp_{key}.schema.yaml"), gen_dp(key, layout, sylls))
    write(os.path.join(OUT, "default.yaml"),
          DEFAULT.format(dp="\n".join(f"  - schema: lemon_dp_{k}" for k in LAYOUTS)))

    # LGPL 数据原样拷贝（含许可证）
    shutil.copy(os.path.join(SRC, "data", "luna", "luna_pinyin.dict.yaml"), OUT)
    for f in ("punctuation.yaml", "symbols.yaml", "key_bindings.yaml"):
        shutil.copy(os.path.join(SRC, "data", "prelude", f), OUT)
    lic = os.path.join(OUT, "licenses")
    os.makedirs(lic)
    shutil.copy(os.path.join(SRC, "data", "luna", "LICENSE"), os.path.join(lic, "rime-luna-pinyin-LGPL-3.0.txt"))
    shutil.copy(os.path.join(SRC, "data", "essay", "LICENSE"), os.path.join(lic, "rime-essay-LGPL-3.0.txt"))
    shutil.copy(os.path.join(SRC, "data", "prelude", "LICENSE"), os.path.join(lic, "rime-prelude-LGPL-3.0.txt"))
    write(os.path.join(lic, "README.txt"),
          "build/luna_pinyin.*.bin 编译自 https://github.com/rime/rime-luna-pinyin（LGPL-3.0）的 luna_pinyin.dict.yaml\n"
          "punctuation.yaml、symbols.yaml、key_bindings.yaml 来自 https://github.com/rime/rime-prelude（LGPL-3.0）\n"
          "build/ 里的词库由上面的词库与 https://github.com/rime/rime-essay（LGPL-3.0）的词频编译而成\n"
          "opencc/ 来自 https://github.com/BYVoid/OpenCC（Apache-2.0）\n"
          "lemon_*.schema.yaml、default.yaml 由 LemonGalaxy 编写（MIT）\n")

    # OpenCC 简体数据
    occ = os.path.join(OUT, "opencc")
    os.makedirs(occ)
    share = os.path.join(HOST, "share", "opencc")
    shutil.copy(os.path.join(share, "t2s.json"), occ)
    # 配置里引用的词典全拷上（新版 OpenCC 还要 CJK_Compatibility_Ideographs / TSCharactersExt）
    for f in sorted(set(re.findall(r'"file":\s*"([^"]+)"', open(os.path.join(share, "t2s.json"), encoding="utf-8").read()))):
        shutil.copy(os.path.join(share, f), occ)

    # 预编：essay.txt 只在编译时用（use_preset_vocabulary），不进 App
    stage = os.path.join(ROOT, "target", "ime-build", "rime-stage")
    if os.path.exists(stage):
        shutil.rmtree(stage)
    shared = os.path.join(stage, "shared")
    shutil.copytree(OUT, shared)
    shutil.copy(os.path.join(SRC, "data", "essay", "essay.txt"), shared)
    user = os.path.join(stage, "user")
    os.makedirs(user)
    env = dict(os.environ, DYLD_LIBRARY_PATH=os.path.join(HOST, "lib"))
    subprocess.run([os.path.join(HOST, "bin", "rime_deployer"), "--build", user, shared, os.path.join(stage, "build")],
                   check=True, env=env, stdout=subprocess.DEVNULL)
    build = os.path.join(OUT, "build")
    os.makedirs(build)
    for f in sorted(os.listdir(os.path.join(stage, "build"))):
        if f.endswith(".bin") or f.endswith(".yaml"):
            shutil.copy(os.path.join(stage, "build", f), build)
    # 词库源文件不进 App：带了它，运行时找不到 essay.txt 校验和对不上，引擎会在用户目录重编一份不带词频的词库
    os.remove(os.path.join(OUT, "luna_pinyin.dict.yaml"))
    total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(OUT) for f in fs)
    print(f"已生成 {OUT}（{total / 1e6:.1f} MB）")


# ---------------------------------------------------------------------------
# 核对：模拟 Rime 拼写运算，比较官方 / 雾凇方案与本表的编码

def rime_rules(path):
    """从方案文件里取 speller/algebra（文件里可能有制表符，YAML 解析器不认，直接按行取）"""
    rules = []
    inside = False
    for line in open(path, encoding="utf-8"):
        s = line.strip()
        if s.startswith("algebra:"):
            inside = True
            continue
        if inside:
            if s.startswith("- "):
                r = s[2:].split("#")[0].strip().strip("'\"")
                if r:
                    rules.append(r)
            elif s and not s.startswith("#"):
                break
    return rules


def apply_rules(rules, syl):
    spellings = {syl}
    for r in rules:
        op, rest = r.split("/", 1)
        sep = "/"
        parts = rest.split(sep)
        if op in ("xform", "derive", "abbrev", "fuzz"):
            pat, rep = parts[0], parts[1]
            rep = re.sub(r"\$(\d)", r"\\\1", rep)
            out = set()
            for s in spellings:
                if re.search(pat, s):
                    t = re.sub(pat, rep, s)
                    out.add(t)
                    if op != "xform":
                        out.add(s)
                else:
                    out.add(s)
            spellings = out
        elif op == "erase":
            spellings = {s for s in spellings if not re.search(parts[0], s)}
        elif op == "xlit":
            a, b = parts[0], parts[1]
            spellings = {s.translate(str.maketrans(a, b)) for s in spellings}
    return spellings


def verify():
    sylls = syllables()
    refs = {
        "ziranma": os.path.join(SRC, "data", "double", "double_pinyin.schema.yaml"),
        "flypy": os.path.join(SRC, "data", "double", "double_pinyin_flypy.schema.yaml"),
        "mspy": os.path.join(SRC, "data", "double", "double_pinyin_mspy.schema.yaml"),
        "abc": os.path.join(SRC, "data", "double", "double_pinyin_abc.schema.yaml"),
        "pyjj": os.path.join(SRC, "data", "double", "double_pinyin_pyjj.schema.yaml"),
        "sogou": os.path.join(SRC, "verify", "double_pinyin_sogou.schema.yaml"),
    }
    bad = 0
    for key, path in refs.items():
        if not os.path.exists(path):
            print(f"{key}: 缺参照文件 {path}")
            continue
        rules = rime_rules(path)
        diffs = []
        for s in sylls:
            codes = dp_codes(LAYOUTS[key], s)
            if not codes:
                continue
            mine = codes[0].lower()
            theirs = {x.lower() for x in apply_rules(rules, s)}
            if mine not in theirs:
                diffs.append(f"{s}: 本表 {mine}，参照 {sorted(theirs)}")
        print(f"{key}: {len(sylls) - len(diffs)}/{len(sylls)} 一致")
        for d in diffs[:30]:
            print("   ", d)
        bad += len(diffs)
    return bad


if __name__ == "__main__":
    if "--verify" in sys.argv:
        sys.exit(1 if verify() else 0)
    main()
