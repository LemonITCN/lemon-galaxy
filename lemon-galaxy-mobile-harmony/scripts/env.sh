#!/bin/bash
# 鸿蒙构建环境：DevEco Studio 自带的 SDK、NDK、hvigor、ohpm、hdc（不在 PATH 里）。
# 用法：source scripts/env.sh。DevEco Studio 装在别处时先设 DEVECO_HOME。
DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
export OHOS_NDK_HOME="${OHOS_NDK_HOME:-$DEVECO_SDK_HOME/default/openharmony}"
export NODE_HOME="${NODE_HOME:-$DEVECO_HOME/tools/node}"
export HVIGORW="$DEVECO_HOME/tools/hvigor/bin/hvigorw.js"
export OHPM="$DEVECO_HOME/tools/ohpm/bin/ohpm"
export HDC="${HDC:-$OHOS_NDK_HOME/toolchains/hdc}"

# Rust 交叉编译到 aarch64-unknown-linux-ohos（ring、opus 等 C 代码用 NDK 里的 clang）
LLVM_BIN="$OHOS_NDK_HOME/native/llvm/bin"
OHOS_CC="$LLVM_BIN/aarch64-unknown-linux-ohos-clang"
OHOS_CXX="$LLVM_BIN/aarch64-unknown-linux-ohos-clang++"
if [ ! -x "$OHOS_CC" ]; then
  # 有的 SDK 没带按目标命名的包装脚本：自己生成一份
  WRAP="${TMPDIR:-/tmp}/lemongalaxy-ohos-clang"
  mkdir -p "$WRAP"
  printf '#!/bin/sh\nexec "%s/clang" --target=aarch64-linux-ohos --sysroot="%s/native/sysroot" -D__MUSL__ "$@"\n' "$LLVM_BIN" "$OHOS_NDK_HOME" > "$WRAP/aarch64-unknown-linux-ohos-clang"
  printf '#!/bin/sh\nexec "%s/clang++" --target=aarch64-linux-ohos --sysroot="%s/native/sysroot" -D__MUSL__ "$@"\n' "$LLVM_BIN" "$OHOS_NDK_HOME" > "$WRAP/aarch64-unknown-linux-ohos-clang++"
  chmod +x "$WRAP"/*
  OHOS_CC="$WRAP/aarch64-unknown-linux-ohos-clang"
  OHOS_CXX="$WRAP/aarch64-unknown-linux-ohos-clang++"
fi
export CC_aarch64_unknown_linux_ohos="$OHOS_CC"
export CXX_aarch64_unknown_linux_ohos="$OHOS_CXX"
export AR_aarch64_unknown_linux_ohos="$LLVM_BIN/llvm-ar"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$OHOS_CC"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_AR="$LLVM_BIN/llvm-ar"
# cmake 构建的 C 库（libopus）用 NDK 的工具链文件
export CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos="$OHOS_NDK_HOME/native/build/cmake/ohos.toolchain.cmake"
export CMAKE_aarch64_unknown_linux_ohos="$OHOS_NDK_HOME/native/build-tools/cmake/bin/cmake"
