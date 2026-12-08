#!/usr/bin/env bash
# 编出内置输入法用的 librime（中州韵引擎，BSD-3）：
#   ThirdParty/Librime.xcframework   iOS 真机 + 模拟器 + macOS（测试用）的静态库（已合并 leveldb / marisa / OpenCC / yaml-cpp），随仓库提交
#   <仓库>/target/ime-build/host      Mac 本机版（rime_deployer 预编词库、OpenCC 简繁数据）
# 源码按固定版本从 GitHub 下载到 <仓库>/target/ime-src（不进 git）。boost 只用头文件，要先 brew install boost。
#   scripts/build-librime.sh [--host-only | --package-only]
set -euo pipefail
cd "$(dirname "$0")/.."
IOS="$PWD"
ROOT="$(cd .. && pwd)"
SRC="$ROOT/target/ime-src"
BUILD="$ROOT/target/ime-build"
HOST_ONLY=0
PACKAGE_ONLY=0
[ "${1:-}" = "--host-only" ] && HOST_ONLY=1
[ "${1:-}" = "--package-only" ] && PACKAGE_ONLY=1   # 各平台已编好，只重新打 xcframework

LIBRIME=rime/librime@492eec0fb6201fa0cf07fe0efd817398392525aa
DEPS=(
  "google/leveldb@bb74ef739973a70ca9f0d90788a1da89b788c0ad leveldb"
  "s-yata/marisa-trie@3e87d53b78e15f2f43783d5e376561a8c9722051 marisa-trie"
  "BYVoid/OpenCC@025f371dc76b598d77384fbdab90c937471844d8 opencc"
  "jbeder/yaml-cpp@56e3bb550c91fd7005566f19c079cb7a503223cf yaml-cpp"
)
BOOST_DIR="$(brew --prefix)/lib/cmake/$(ls "$(brew --prefix)/lib/cmake" | grep -m1 '^Boost-')"
[ -f "$BOOST_DIR/BoostConfig.cmake" ] || { echo "缺 boost：brew install boost" >&2; exit 1; }
JOBS="$(sysctl -n hw.ncpu)"

# 下载并解开一个 GitHub 仓库的固定提交（git clone 在本机网络下常常卡住，tarball 快得多）
fetch() {
  local spec="$1" dir="$2" repo="${1%@*}" rev="${1#*@}"
  [ -f "$dir/.rev" ] && [ "$(cat "$dir/.rev")" = "$rev" ] && return
  mkdir -p "$SRC/tarballs"
  local tgz="$SRC/tarballs/$(basename "$dir")-$rev.tgz"
  [ -s "$tgz" ] || curl -fsSL --retry 5 --retry-all-errors -o "$tgz" "https://codeload.github.com/$repo/tar.gz/$rev"
  rm -rf "$dir" && mkdir -p "$dir"
  tar xzf "$tgz" -C "$dir" --strip-components 1
  echo "$rev" > "$dir/.rev"
}

fetch "$LIBRIME" "$SRC/librime"
for d in "${DEPS[@]}"; do
  set -- $d
  fetch "$1" "$SRC/librime/deps/$2"
done

# 一个平台：依赖 → librime（静态）。参数：名字、cmake 平台参数...
build_platform() {
  local name="$1"; shift
  local prefix="$BUILD/$name"
  local common=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix"
                -DCMAKE_FIND_ROOT_PATH="$prefix" -DCMAKE_POSITION_INDEPENDENT_CODE=ON
                -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "$@")
  local b="$BUILD/obj-$name"
  mkdir -p "$prefix" "$b"

  cmake -S "$SRC/librime/deps/leveldb" -B "$b/leveldb" "${common[@]}" -DBUILD_SHARED_LIBS=OFF \
    -DLEVELDB_BUILD_TESTS=OFF -DLEVELDB_BUILD_BENCHMARKS=OFF -DLEVELDB_INSTALL=ON >/dev/null
  cmake --build "$b/leveldb" --target install -j "$JOBS" >/dev/null

  cmake -S "$SRC/librime/deps/marisa-trie" -B "$b/marisa" "${common[@]}" -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_TESTING=OFF -DENABLE_TOOLS=OFF >/dev/null
  cmake --build "$b/marisa" --target install -j "$JOBS" >/dev/null

  cmake -S "$SRC/librime/deps/yaml-cpp" -B "$b/yaml-cpp" "${common[@]}" -DBUILD_SHARED_LIBS=OFF \
    -DYAML_CPP_BUILD_CONTRIB=OFF -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF >/dev/null
  cmake --build "$b/yaml-cpp" --target install -j "$JOBS" >/dev/null

  # OpenCC 用上面那份 marisa（不然合并静态库时两份 marisa 符号重复）。
  # 交叉编译时 OpenCC 的词典数据要在构建时跑它自己的工具生成，跑不了：只编库，头文件自己装
  cmake -S "$SRC/librime/deps/opencc" -B "$b/opencc" "${common[@]}" -DBUILD_SHARED_LIBS=OFF \
    -DUSE_SYSTEM_MARISA=ON -DCMAKE_CXX_FLAGS="-I$prefix/include" -DBUILD_DOCUMENTATION=OFF -DENABLE_GTEST=OFF -DENABLE_BENCHMARK=OFF -DBUILD_PYTHON=OFF \
    -DBUILD_OPENCC_JIEBA_PLUGIN=OFF -DOPENCC_ENABLE_INSTALL=$([ "$name" = host ] && echo ON || echo OFF) >/dev/null
  if [ "$name" = host ]; then
    cmake --build "$b/opencc" --target install -j "$JOBS" >/dev/null
  else
    cmake --build "$b/opencc" --target libopencc -j "$JOBS" >/dev/null
    mkdir -p "$prefix/include/opencc" "$prefix/lib"
    cp "$SRC/librime/deps/opencc/src/"*.hpp "$SRC/librime/deps/opencc/src/"*.h "$prefix/include/opencc/"
    find "$b/opencc/src" -maxdepth 1 \( -name '*.h' -o -name '*.hpp' \) -exec cp {} "$prefix/include/opencc/" \;
    cp "$(find "$b/opencc" -name 'libopencc*.a' | head -1)" "$prefix/lib/libopencc.a"
  fi

  local shared=OFF
  [ "$name" = host ] && shared=ON
  cmake -S "$SRC/librime" -B "$b/librime" "${common[@]}" -DBoost_DIR="$BOOST_DIR" \
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
    -DBUILD_STATIC=ON -DBUILD_SHARED_LIBS=$shared -DBUILD_TEST=OFF -DBUILD_DATA=OFF -DBUILD_SAMPLE=OFF \
    -DENABLE_LOGGING=OFF -DENABLE_EXTERNAL_PLUGINS=OFF -DENABLE_TIMESTAMP=OFF >/dev/null
  cmake --build "$b/librime" --target install -j "$JOBS" >/dev/null
  echo "已编：$name → $prefix"
}

MAC_COMMON=(-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0)
if [ "$PACKAGE_ONLY" = 0 ]; then
build_platform host "${MAC_COMMON[@]}"
[ "$HOST_ONLY" = 1 ] && exit 0

IOS_COMMON=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0)
build_platform ios "${IOS_COMMON[@]}" -DCMAKE_OSX_SYSROOT=iphoneos
build_platform ios-sim "${IOS_COMMON[@]}" -DCMAKE_OSX_SYSROOT=iphonesimulator
# macOS 静态切片：GalaxyIme 在 Mac 上 swift test 用（host 那份是动态库 + 工具）
build_platform macos "${MAC_COMMON[@]}"
fi

# 合并成一个静态库 + 头文件 + 模块表，打成 xcframework。
# 头文件放 Headers/Librime/ 子目录：SwiftPM 把各 xcframework 的 Headers 拷到同一个 include/，模块表放顶层会和内核的撞
package_xcf() {
  local OUT="$BUILD/xcf" H="$BUILD/xcf/headers/Librime"
  rm -rf "$OUT" && mkdir -p "$H"
  for h in rime_api.h rime_api_deprecated.h rime_api_stdbool.h rime_levers_api.h; do
    [ -f "$BUILD/ios/include/$h" ] && cp "$BUILD/ios/include/$h" "$H/"
  done
  cat > "$H/module.modulemap" <<'EOF2'
module Librime {
    header "rime_api.h"
    link "c++"
    export *
}
EOF2
  local ARGS=()
  for p in ios ios-sim macos; do
    mkdir -p "$OUT/$p"
    libtool -static -no_warning_for_no_symbols -o "$OUT/$p/librime.a" \
      "$BUILD/$p/lib/librime.a" "$BUILD/$p/lib/libleveldb.a" "$BUILD/$p/lib/libmarisa.a" \
      "$BUILD/$p/lib/libopencc.a" "$BUILD/$p/lib/libyaml-cpp.a"
    ARGS+=(-library "$OUT/$p/librime.a" -headers "$OUT/headers")
  done
  rm -rf ThirdParty/Librime.xcframework
  mkdir -p ThirdParty
  xcodebuild -create-xcframework "${ARGS[@]}" -output ThirdParty/Librime.xcframework >/dev/null
  cp "$SRC/librime/LICENSE" ThirdParty/Librime.LICENSE
  echo "已生成 ThirdParty/Librime.xcframework（librime ${LIBRIME#*@}）"
}
package_xcf
