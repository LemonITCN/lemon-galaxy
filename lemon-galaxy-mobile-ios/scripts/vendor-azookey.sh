#!/usr/bin/env bash
# 把日文假名汉字转换 azooKey（MIT）组装成仓库内的本地 Swift 包 ThirdParty/AzooKey，随仓库提交：
#   azooKey 运行时三个模块（SwiftUtils、EfficientNGram、KanaKanjiConverterModule）+ 默认词典（Apache-2.0）
#   它依赖的 swift-algorithms / swift-numerics（RealModule）/ swift-collections（OrderedCollections、HeapModule）只取用到的模块
# 不用 SwiftPM 直接拉 GitHub：本机网络 git 走 GitHub 只有几十 KB/s，词典仓库 100 多 MB 拉不完；tarball / raw 文件快得多。
# 精简：不带 Zenzai（神经网络转换，要 llama.cpp）、表情词典（仓库没有许可证）；EfficientNGram 只在 Zenzai 下有用，
# 它的分词器换成空壳，免得拉 swift-tokenizers。
#   scripts/vendor-azookey.sh
set -euo pipefail
cd "$(dirname "$0")/.."
IOS="$PWD"
SRC="$(cd .. && pwd)/target/ime-src/azookey"
OUT="$IOS/ThirdParty/AzooKey"

AKKC=v0.11.2
DICT=832fbb0d3039dfaa4b2183956f3d96f6b07eec4d   # AzooKeyKanaKanjiConverter v0.11.2 引用的 azooKey_dictionary_storage
ALGORITHMS=1.2.1
NUMERICS=1.1.1
COLLECTIONS=1.1.4

mkdir -p "$SRC"
tarball() {  # 仓库 版本 目录名
  local tgz="$SRC/$3-$2.tgz"
  [ -s "$tgz" ] || curl -fsSL --retry 5 --retry-all-errors -o "$tgz" "https://codeload.github.com/$1/tar.gz/$2"
  if [ ! -f "$SRC/$3/.rev" ] || [ "$(cat "$SRC/$3/.rev")" != "$2" ]; then
    mkdir -p "$SRC/$3.new"
    tar xzf "$tgz" -C "$SRC/$3.new" --strip-components 1
    [ -d "$SRC/$3" ] && mv "$SRC/$3" "$SRC/$3.old.$$"
    mv "$SRC/$3.new" "$SRC/$3"
    echo "$2" > "$SRC/$3/.rev"
  fi
}
tarball azooKey/AzooKeyKanaKanjiConverter "$AKKC" akkc
tarball ensan-hcl/azooKey_dictionary_storage "$DICT" dict
tarball apple/swift-algorithms "$ALGORITHMS" algorithms
tarball apple/swift-numerics "$NUMERICS" numerics

# swift-collections 整个仓库很大，只按文件取用到的三个模块
COL="$SRC/collections-$COLLECTIONS"
if [ ! -f "$COL/.done-$COLLECTIONS-3" ]; then
  mkdir -p "$COL"
  # 目录树：匿名调 GitHub API 每小时只有 60 次，装了 gh 就用它；取到过就不再取
  if [ ! -s "$COL/tree.json" ]; then
    if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
      gh api "repos/apple/swift-collections/git/trees/$COLLECTIONS?recursive=1" > "$COL/tree.json"
    else
      curl -fsSL --retry 5 --retry-all-errors "https://api.github.com/repos/apple/swift-collections/git/trees/$COLLECTIONS?recursive=1" -o "$COL/tree.json"
    fi
  fi
  # 并发取文件（文件名里有空格，URL 要转义）
  python3 -I - "$COL" "$COLLECTIONS" <<'EOF'
import json, os, sys, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
col, tag = sys.argv[1], sys.argv[2]
tree = json.load(open(os.path.join(col, "tree.json")))
files = [x["path"] for x in tree["tree"] if x["type"] == "blob" and x["path"].endswith(".swift")
         and x["path"].split("/")[:2] in (["Sources", m] for m in ("OrderedCollections", "HeapModule", "InternalCollectionsUtilities"))]
files.append("LICENSE.txt")
def get(path):
    dest = os.path.join(col, path)
    if os.path.exists(dest):
        return
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    url = f"https://raw.githubusercontent.com/apple/swift-collections/{tag}/" + urllib.parse.quote(path)
    for attempt in range(5):
        try:
            data = urllib.request.urlopen(url, timeout=60).read()
            break
        except Exception:
            if attempt == 4:
                raise
    with open(dest + ".part", "wb") as f:
        f.write(data)
    os.replace(dest + ".part", dest)
with ThreadPoolExecutor(8) as pool:
    list(pool.map(get, files))
print(f"swift-collections {tag}：{len(files)} 个文件")
EOF
  touch "$COL/.done-$COLLECTIONS-3"
fi

# 组装
[ -d "$OUT" ] && mv "$OUT" "$OUT.old.$$" && trap 'rm -rf "$OUT.old.$$"' EXIT
mkdir -p "$OUT/Sources" "$OUT/LICENSES"
cp -R "$SRC/akkc/Sources/SwiftUtils" "$SRC/akkc/Sources/KanaKanjiConverterModule" "$OUT/Sources/"
mkdir -p "$OUT/Sources/EfficientNGram"
cp "$SRC/akkc/Sources/EfficientNGram/Inference.swift" "$SRC/akkc/Sources/EfficientNGram/Trainer.swift" "$OUT/Sources/EfficientNGram/"
cat > "$OUT/Sources/EfficientNGram/Tokenizer.swift" <<'EOF'
// LemonGalaxy 精简版：分词器只给 Zenzai 用，这里不带 Zenzai，换成空壳（原版依赖 swift-tokenizers）
import Foundation

public struct ZenzTokenizer {
    public init() {}
    func encode(text _: String) -> [Int] { [] }
    func decode(tokens _: [Int]) -> String { "" }
    var startTokenID: Int { 0 }
    var endTokenID: Int { 0 }
    var vocabSize: Int { 6000 }
}
EOF
mkdir -p "$OUT/Sources/AzooKeyDictionary"
cp -R "$SRC/dict/Dictionary" "$OUT/Sources/AzooKeyDictionary/"
cat > "$OUT/Sources/AzooKeyDictionary/AzooKeyDictionary.swift" <<'EOF'
// 随包带的 azooKey 默认词典（azooKey_dictionary_storage，Apache-2.0）
public import Foundation
@_exported public import KanaKanjiConverterModule

public extension KanaKanjiConverter {
    static func withBundledDictionary(preloadDictionary: Bool = false) -> KanaKanjiConverter {
        let base = Bundle.module.resourceURL ?? Bundle.module.bundleURL
        let url = base.appendingPathComponent("Dictionary", isDirectory: true)
        return KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: url, preloadDictionary: preloadDictionary))
    }
}
EOF
cp -R "$SRC/algorithms/Sources/Algorithms" "$OUT/Sources/"
cp -R "$SRC/numerics/Sources/RealModule" "$SRC/numerics/Sources/_NumericsShims" "$OUT/Sources/"
cp -R "$COL/Sources/OrderedCollections" "$COL/Sources/HeapModule" "$COL/Sources/InternalCollectionsUtilities" "$OUT/Sources/"
find "$OUT/Sources" \( -name '*.docc' -o -name 'CMakeLists.txt' -o -name 'README.md' -o -name '*.gyb' \) -prune -exec rm -rf {} +

cp "$SRC/akkc/LICENSE" "$OUT/LICENSES/AzooKeyKanaKanjiConverter-MIT.txt"
cp "$SRC/dict/LICENSE" "$OUT/LICENSES/azooKey_dictionary_storage-Apache-2.0.txt"
cp "$SRC/algorithms/LICENSE.txt" "$OUT/LICENSES/swift-algorithms-Apache-2.0.txt"
cp "$SRC/numerics/LICENSE.txt" "$OUT/LICENSES/swift-numerics-Apache-2.0.txt"
cp "$COL/LICENSE.txt" "$OUT/LICENSES/swift-collections-Apache-2.0.txt"

cat > "$OUT/Package.swift" <<'EOF'
// swift-tools-version: 6.1
// 由 scripts/vendor-azookey.sh 生成，不要手改。
// azooKey 假名汉字转换（AzooKeyKanaKanjiConverter v0.11.2，MIT）的精简本地包：不带 Zenzai、表情词典；
// 依赖的 swift-algorithms / swift-numerics / swift-collections 只取用到的模块（Apache-2.0），许可证见 LICENSES/。
import PackageDescription

let azooKeySettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]
let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "AzooKey",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "AzooKeyDictionary", targets: ["AzooKeyDictionary"]),
    ],
    targets: [
        .target(name: "_NumericsShims", path: "Sources/_NumericsShims"),
        .target(name: "RealModule", dependencies: ["_NumericsShims"], path: "Sources/RealModule", swiftSettings: swift5),
        .target(name: "Algorithms", dependencies: ["RealModule"], path: "Sources/Algorithms", swiftSettings: swift5),
        .target(name: "InternalCollectionsUtilities", path: "Sources/InternalCollectionsUtilities", swiftSettings: swift5),
        .target(name: "OrderedCollections", dependencies: ["InternalCollectionsUtilities"], path: "Sources/OrderedCollections", swiftSettings: swift5),
        .target(name: "HeapModule", dependencies: ["InternalCollectionsUtilities"], path: "Sources/HeapModule", swiftSettings: swift5),
        .target(name: "SwiftUtils", dependencies: ["Algorithms"], path: "Sources/SwiftUtils", swiftSettings: azooKeySettings),
        .target(name: "EfficientNGram", path: "Sources/EfficientNGram", swiftSettings: azooKeySettings),
        .target(
            name: "KanaKanjiConverterModule",
            dependencies: ["SwiftUtils", "EfficientNGram", "OrderedCollections", "HeapModule", "Algorithms"],
            path: "Sources/KanaKanjiConverterModule",
            swiftSettings: azooKeySettings
        ),
        .target(
            name: "AzooKeyDictionary",
            dependencies: ["KanaKanjiConverterModule"],
            path: "Sources/AzooKeyDictionary",
            resources: [.copy("Dictionary")],
            swiftSettings: azooKeySettings
        ),
    ]
)
EOF
du -sh "$OUT"
echo "已生成 ThirdParty/AzooKey（azooKey $AKKC）"
