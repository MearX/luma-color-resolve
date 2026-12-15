#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bundle=LumaColor110.ofx.bundle
dst="/Library/OFX/Plugins/$bundle"
codesign --verify --deep --strict "build/$bundle"
if [[ -L "$dst" || -e "$dst/Contents" ]];then
 echo "已有同名插件，未覆盖。"
 diff -qr "build/$bundle" "$dst"
else
 stage=$(mktemp -d /private/tmp/LumaColor110.XXXXXXXX)
 ditto "build/$bundle" "$stage/$bundle"
 codesign --verify --deep --strict "$stage/$bundle"
 if [[ -w /Library/OFX/Plugins && ! -e "$dst" ]]; then
  /bin/cp -Rn "$stage/$bundle" "$dst"
 else
  /usr/bin/osascript - "$stage/$bundle" "$dst" <<'APPLESCRIPT'
on run args
 set src to quoted form of (item 1 of args)
 set dst to quoted form of (item 2 of args)
 do shell script "set -e; /bin/test ! -L " & dst & "; /bin/test ! -e " & dst & "/Contents; /bin/mkdir -p " & dst & "; /bin/cp -Rn " & src & "/Contents " & dst & "/Contents" with prompt "完成映色 Luma Color 1.1 安装，将已验证的插件从临时目录复制到 /Library/OFX/Plugins。" with administrator privileges
end run
APPLESCRIPT
 fi
fi
codesign --verify --deep --strict "$dst"
diff -qr "build/$bundle" "$dst"
build/probe "$dst/Contents/MacOS/LumaColor110.ofx"
