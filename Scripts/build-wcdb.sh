#!/bin/bash
# 从 Tencent/wcdb 指定 tag 构建 WCDBSwift.xcframework，安装到所在本地包的 Binaries/。
# 通用脚本：通过自身位置反推包根目录，不依赖工程名、包名或版本控制系统。
# 用法：bash Scripts/build-wcdb.sh [--install] [--verbose]
set -euo pipefail

# ===== 配置区：移植到新工程时只需改这里 =====
WCDB_TAG="v2.1.17"          # 上游 tag，升级时改
DEPLOYMENT_TARGET="15.0"    # 目标工程 platforms 中声明的 iOS 部署目标
                            # 需不低于当前 Xcode SDK 支持的最低部署目标（本例 15.0）
# ==========================================

XC_NAME="WCDBSwift.xcframework"
FW_NAME="WCDBSwift"                     # xcframework 内 .framework / 二进制名
PACKAGE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BINARIES_DIR="$PACKAGE_ROOT/Binaries"
WORK_DIR="${WORK_DIR:-/tmp/wcdb-build}"
SRC_DIR="$WORK_DIR/wcdb-src"
OUT_DIR="$WORK_DIR/out"
BUILD_LOG="$WORK_DIR/build.log"
SYMBOLS_STAGE="$WORK_DIR/symbols"
INSTALL=0
VERBOSE=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --verbose) VERBOSE=1 ;;
    *) echo "未知参数: $arg（只支持 --install / --verbose）" >&2; exit 2 ;;
  esac
done

echo "==> 包根:          $PACKAGE_ROOT"
echo "==> WCDB tag:      $WCDB_TAG"
echo "==> 部署目标:      $DEPLOYMENT_TARGET"
echo "==> 工作目录:      $WORK_DIR"
echo "==> 构建日志:      $BUILD_LOG$([[ "$VERBOSE" == "1" ]] && echo "（--verbose：同时实时输出）" || echo "（构建步安静模式，加 --verbose 可实时查看）")"

# --- 1. 拉源码（浅克隆 + 浅子模块；本步日志保留原样，便于看出子模块是否拉全） ---
rm -rf "$SRC_DIR" "$OUT_DIR" "$SYMBOLS_STAGE"
rm -f "$BUILD_LOG"
mkdir -p "$WORK_DIR" "$OUT_DIR"

echo "==> [1/5] clone Tencent/wcdb @ $WCDB_TAG"
git clone --depth 1 --branch "$WCDB_TAG" \
  https://github.com/Tencent/wcdb.git "$SRC_DIR"

echo "==> 更新子模块（openssl / sqlcipher / zstd）"
git -C "$SRC_DIR" submodule update --init --recursive --depth 1

BUILD_SCRIPT="$SRC_DIR/tools/version/build_xcframework.sh"
if [[ ! -x "$BUILD_SCRIPT" ]]; then
  echo "错误: 找不到可执行构建脚本 $BUILD_SCRIPT" >&2
  echo "该 tag 的脚本可能已改名或换参数，先 head -80 看一下再跑。" >&2
  exit 1
fi

# --- 预处理：统一检出源码的部署目标 ---
# 新版 Xcode SDK 不再接受过低的 IPHONEOS_DEPLOYMENT_TARGET（本例下限 15.0），
# 而上游 xcconfig / pbxproj 仍写 8.0 / 11.0。只改 /tmp 临时检出，不动上游与目标工程。
echo "==> 预处理: 统一检出源码的部署目标为 $DEPLOYMENT_TARGET"
find "$SRC_DIR" \( -name "*.xcconfig" -o -name "project.pbxproj" \) -type f -print0 |
  while IFS= read -r -d '' f; do
    perl -pi -e "s/IPHONEOS_DEPLOYMENT_TARGET\s*=\s*[0-9.]+/IPHONEOS_DEPLOYMENT_TARGET = ${DEPLOYMENT_TARGET}/g" "$f"
  done

# --- 2. 打包（仅本步压缩日志） ---
# --platforms 是空格分隔的多值参数（官方脚本连续收集非 -- 开头的 token），不是逗号分隔。
# WCDBSwift scheme 由官方脚本自动追加 BUILD_LIBRARY_FOR_DISTRIBUTION=YES，此处不重复设置。
echo "==> [2/5] 构建 xcframework（ios + ios-simulator）"

run_upstream_build() {
  ( cd "$SRC_DIR"
    ./tools/version/build_xcframework.sh \
        --scheme WCDBSwift \
        --configuration Release \
        --platforms ios ios-simulator \
        --output "$OUT_DIR" )
}

if [[ "$VERBOSE" == "1" ]]; then
  # 实时全量输出，同时留档；pipefail 会让构建失败时脚本直接退出
  run_upstream_build 2>&1 | tee "$BUILD_LOG"
else
  if ! run_upstream_build > "$BUILD_LOG" 2>&1; then
    echo "错误: 构建失败，日志尾部如下：" >&2
    tail -n 80 "$BUILD_LOG" >&2
    if grep -q "range of supported deployment target versions" "$BUILD_LOG"; then
      echo "提示: 当前 Xcode SDK 的最低部署目标高于脚本配置，把 DEPLOYMENT_TARGET 调到该范围下限以上再重跑。" >&2
    fi
    echo "完整日志: $BUILD_LOG" >&2
    exit 1
  fi
fi
echo "==> 构建完成，日志: $BUILD_LOG"

XC_PATH="$(find "$OUT_DIR" -maxdepth 3 -type d -name "$XC_NAME" -print -quit)"
if [[ -z "$XC_PATH" ]]; then
  echo "错误: 在 $OUT_DIR 下没找到 $XC_NAME，构建脚本产物路径可能变了。" >&2
  find "$OUT_DIR" -maxdepth 3 -print >&2
  exit 1
fi
echo "==> 产物: $XC_PATH"

# --- 3. 验包（关键项失败即退出） ---
# 注意：XCFramework 根目录的 Info.plist 只有 AvailableLibraries，不含 MinimumOSVersion；
# 部署目标要读切片内二进制的 LC_BUILD_VERSION / minos。
echo "==> [3/5] 验包"
INFO="$XC_PATH/Info.plist"
[[ -f "$INFO" ]] || { echo "错误: 缺 Info.plist" >&2; exit 1; }

PLIST_TXT="$(plutil -p "$INFO")"
echo "$PLIST_TXT" | grep -q '"LibraryIdentifier" => "ios-arm64"' || {
  echo "错误: AvailableLibraries 里没找到真机切片 ios-arm64" >&2; exit 1;
}
echo "$PLIST_TXT" | grep -q '"LibraryIdentifier" => ".*simulator"' || {
  echo "错误: AvailableLibraries 里没找到模拟器切片" >&2; exit 1;
}
echo "==> 真机 + 模拟器切片 OK"

INTERFACE_COUNT="$(find "$XC_PATH" -name "*.swiftinterface" | wc -l | tr -d ' ')"
if [[ "$INTERFACE_COUNT" == "0" ]]; then
  echo "错误: 没有 .swiftinterface，说明库演化没生效（BUILD_LIBRARY_FOR_DISTRIBUTION）。" >&2
  echo "跨 Xcode 版本会报 module compiled with Swift X cannot be imported by Swift Y。" >&2
  exit 1
fi
echo "==> .swiftinterface 文件数: $INTERFACE_COUNT"

IOS_SLICE="$(find "$XC_PATH" -maxdepth 1 -type d -name "ios-arm64*" ! -name "*simulator*" -print -quit)"
FW_BIN="$IOS_SLICE/$FW_NAME.framework/$FW_NAME"
[[ -f "$FW_BIN" ]] || { echo "错误: 找不到真机切片二进制 $FW_BIN" >&2; exit 1; }

MINOS="$(otool -arch arm64 -l "$FW_BIN" | awk '
  /cmd LC_BUILD_VERSION/       { p=1 }
  p && /minos/                 { print $2; exit }
  /cmd LC_VERSION_MIN_IPHONEOS/{ q=1 }
  q && /version/               { print $2; exit }
')"
if [[ -z "$MINOS" ]]; then
  FW_INFO="$IOS_SLICE/$FW_NAME.framework/Info.plist"
  if [[ -f "$FW_INFO" ]]; then
    MINOS="$(plutil -extract MinimumOSVersion raw -o - "$FW_INFO" 2>/dev/null || true)"
  fi
fi
if [[ -z "$MINOS" ]]; then
  echo "错误: 读不到产物部署目标（LC_BUILD_VERSION / minos 与 framework Info.plist 都没有）。" >&2
  exit 1
fi

version_le() {
  awk -v a="$1" -v b="$2" 'BEGIN{
    split(a,x,"."); split(b,y,".");
    if (x[1]+0 != y[1]+0) exit (x[1]+0 < y[1]+0 ? 0 : 1)
    exit (x[2]+0 <= y[2]+0 ? 0 : 1)
  }'
}
if ! version_le "$MINOS" "$DEPLOYMENT_TARGET"; then
  echo "错误: 产物部署目标 $MINOS 高于配置 $DEPLOYMENT_TARGET，调整 DEPLOYMENT_TARGET 再重跑。" >&2
  exit 1
fi
echo "==> 产物部署目标: $MINOS (<= $DEPLOYMENT_TARGET)"

# --- 3.5 校验内嵌调试符号（dSYM）；-archive 输入时 Xcode 会自动收进各切片 dSYMs/ ---
echo "==> 校验内嵌调试符号（dSYM）"

uuids_of() {
  local p="$1" f
  if [[ -d "$p" ]]; then
    while IFS= read -r f; do
      xcrun dwarfdump --uuid "$f" 2>/dev/null
    done < <(find "$p/Contents/Resources/DWARF" -type f 2>/dev/null)
  else
    xcrun dwarfdump --uuid "$p" 2>/dev/null
  fi | grep -Eio '[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}' \
     | tr '[:lower:]' '[:upper:]' | LC_ALL=C sort -u || true
}

FW_UUIDS="$(uuids_of "$FW_BIN")"
echo "    真机二进制 UUID: ${FW_UUIDS//$'\n'/ }"

DSYM_COUNT=0
MATCH=0
while IFS= read -r -d '' dsym; do
  DSYM_COUNT=$((DSYM_COUNT + 1))
  D_UUIDS="$(uuids_of "$dsym")"
  echo "    ${dsym#$XC_PATH/}: ${D_UUIDS//$'\n'/ }"
  if comm -12 <(echo "$FW_UUIDS") <(echo "$D_UUIDS") | grep -q .; then
    MATCH=1
  fi
done < <(find "$XC_PATH" -path "*/dSYMs/*.dSYM" -type d -print0)

if [[ "$DSYM_COUNT" == "0" ]]; then
  echo "错误: xcframework 切片里没有 dSYMs，线上 crash 将无法符号化 WCDBSwift 栈帧。" >&2
  echo "检查上游 DEBUG_INFORMATION_FORMAT 是否为 dwarf-with-dsym。" >&2
  exit 1
fi
if [[ "$MATCH" != "1" ]]; then
  echo "错误: 真机二进制与所有内嵌 dSYM 的 UUID 都不匹配。" >&2
  exit 1
fi
echo "==> 内嵌 dSYM 就绪（$DSYM_COUNT 个），真机 UUID 已校验"

# --- 4. 指纹（path 形式不需要 checksum，这里只给人核对用） ---
echo "==> [4/5] 计算整包聚合 sha256，回填到 Binaries/README.md"
FINGERPRINT="$(cd "$(dirname "$XC_PATH")" && \
  find "$(basename "$XC_PATH")" -type f | LC_ALL=C sort | \
  xargs shasum -a 256 | shasum -a 256 | awk '{print $1}')"
echo "    sha256:       $FINGERPRINT"
echo "    构建工具链:   $(xcodebuild -version | tr '\n' ' ')"
echo "    SDK:          $(xcodebuild -showsdks 2>/dev/null | grep -o 'iphoneos[0-9.]*' | tail -1 || echo 未知)"

# --- 5. 安装 ---
if [[ "$INSTALL" == "1" ]]; then
  echo "==> [5/5] 覆盖安装到 $BINARIES_DIR"
  mkdir -p "$BINARIES_DIR"
  rm -rf "$BINARIES_DIR/$XC_NAME"
  cp -R "$XC_PATH" "$BINARIES_DIR/$XC_NAME"
  echo "==> 已安装: $BINARIES_DIR/$XC_NAME"
  cat <<'EOF'

接下来按 Binaries/README.md 执行：
  1. 把上面打印的 sha256、工具链版本、真机 UUID 回填 README
  2. 退出 Xcode，清理本次工程对应的 DerivedData
  3. File → Packages → Reset Package Caches
  4. Clean Build Folder → Build，看 Ld 日志里的 -framework /
     -F.../PackageFrameworks / -rpath，并确认没有源码核心的编译步骤
  5. 真机启动 + 模拟器运行 + 一次实际能力验证
  6. 归档后按 README 复核 .xcarchive/dSYMs/ 的 UUID
  7. 按所用版本控制把 Binaries/ 与 README 一并入库
  8. 上传崩溃监控后台时从 Binaries/WCDBSwift.xcframework/ios-arm64/dSYMs/ 取真机那份 dSYM
EOF
else
  echo "==> [5/5] 未加 --install，产物留在 $WORK_DIR"
  echo "    确认无误后重跑: bash Scripts/build-wcdb.sh --install"
fi
