#!/bin/zsh
# 把源码做成「CutCut.app」。用法：./build.sh [输出位置]，默认放在上一层文件夹。
# （程序内部的名字还叫 Lapian2，存数据的文件夹也没改名，这样旧的工程和设置都接得上。）
# 只需要苹果的命令行开发者工具（xcode-select --install），不需要完整的 Xcode。
set -e
cd "$(dirname "$0")"
OUT="${1:-../CutCut.app}"

# 只装了命令行工具的电脑上，最新的开发包里可能缺 SwiftUI 的编译插件（报错里会提到 SwiftUIMacros）。
# 遇到这种情况就改用电脑上留着的上一版开发包再编一次；应用最低支持 macOS 14，不受影响。
SDK_ARGS=()
compile() {
  local log
  log="$(mktemp)"
  if swift build -c release --arch "$1" --product Lapian2 $SDK_ARGS > "$log" 2>&1; then
    tail -1 "$log"
    return 0
  fi
  if [ ${#SDK_ARGS} -eq 0 ] && grep -q "SwiftUIMacros" "$log"; then
    local dev older
    dev="$(xcode-select -p)"
    older=("$dev"/SDKs/MacOSX26.*.sdk(N) "$dev"/SDKs/MacOSX15.*.sdk(N))
    if [ ${#older} -gt 0 ]; then
      SDK_ARGS=(--sdk "${older[1]}")
      echo "  最新的开发包缺 SwiftUI 插件，改用 ${older[1]:t}"
      compile "$1"
      return $?
    fi
  fi
  grep -E "error" "$log" | head -20
  echo "编译失败。完整记录：$log"
  return 1
}

# 有的编译工具把两种芯片的结果放在同一个位置，后编的会盖掉先编的：每编完一种就先拿出来。
PARTS="$(mktemp -d)"
echo "编译（Apple 芯片）…"
compile arm64
cp "$(swift build -c release --arch arm64 $SDK_ARGS --show-bin-path)/Lapian2" "$PARTS/arm64"
echo "编译（Intel 芯片）…"
compile x86_64
cp "$(swift build -c release --arch x86_64 $SDK_ARGS --show-bin-path)/Lapian2" "$PARTS/x86_64"

TMP="$(mktemp -d)/CutCut.app"
mkdir -p "$TMP/Contents/MacOS" "$TMP/Contents/Resources"
lipo -create "$PARTS/arm64" "$PARTS/x86_64" -output "$TMP/Contents/MacOS/CutCut"
# 去掉调试记录：里面带着编译这台电脑上的文件夹路径（含用户名），不该跟着安装包发出去
strip -S "$TMP/Contents/MacOS/CutCut" 2>/dev/null
if LC_ALL=C grep -a -q "/Users/" "$TMP/Contents/MacOS/CutCut"; then
  echo "程序里还带着本机路径，没法发布。"; exit 1
fi
cp Info.plist "$TMP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$TMP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$TMP" 2>&1 | tail -1

mkdir -p "$(dirname "$OUT")"
rm -rf "$OUT"
mv "$TMP" "$OUT"
echo "做好了：$OUT"
lipo -archs "$OUT/Contents/MacOS/CutCut"
