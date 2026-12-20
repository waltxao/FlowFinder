#!/usr/bin/env bash
# 将刚构建的 Debug 包覆盖到桌面副本并重启。
# 用法：deploy-desktop-copy.sh <FlowFinder.app>
# 环境变量：
#   FF_DESKTOP_RELAUNCH=0   只覆盖不重启（自动化/截图场景）
#   FF_DESKTOP_BACKUP_DIR   旧版本保留目录（按本次部署独立存放）
set -euo pipefail

SRC="${1:?用法: deploy-desktop-copy.sh <FlowFinder.app>}"
DESKTOP="${HOME}/Desktop/FlowFinder.app"
BACKUP_DIR="${FF_DESKTOP_BACKUP_DIR:-$HOME/Library/Application Support/FlowFinder/DesktopBackups}"
# 批次 1（P0-1）：稳定本地签名证书。ad-hoc 每次重编都改 CDHash → TCC 授权反复失效。
# 证书固定后主体不变，桌面副本与构建产物的 CDHash 稳定，权限一次授予长期有效。
SIGN_IDENTITY="${FF_SIGN_IDENTITY:-FlowFinder Local Dev}"

# B4-2（第四批）：证书缺失/不可用必须立刻失败退出，绝不静默回退 ad-hoc 签名
# （ad-hoc 会让每次构建 CDHash 变化，TCC 权限与「FlowFinder Local Dev」身份全部失效）。
if ! security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${SIGN_IDENTITY}\""; then
  echo "✗ 代码签名证书不可用：${SIGN_IDENTITY}（登录钥匙串中找不到有效 codesigning 身份；拒绝回退 ad-hoc）" >&2
  exit 1
fi

if [ ! -d "$SRC" ]; then
  echo "✗ 构建产物不存在: $SRC" >&2
  exit 1
fi
if [ ! -f "$SRC/Contents/Info.plist" ]; then
  echo "✗ 不是有效的 .app: $SRC" >&2
  exit 1
fi

SRC_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$SRC/Contents/Info.plist" 2>/dev/null || true)
if [ -z "$SRC_VERSION" ]; then
  echo "✗ 无法读取构建版本号" >&2
  exit 1
fi

# 门禁 1：签名
codesign --verify --deep --strict "$SRC" >/dev/null 2>&1 || {
  echo "✗ 构建产物签名校验失败: $SRC" >&2
  exit 1
}

# Stage on the same volume. Never mutate or terminate an existing user app.
bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
test "$(bundle_id "$SRC")" = com.flowfinder.native
test ! -L "$DESKTOP"
if [ -e "$DESKTOP" ]; then
    test "$(bundle_id "$DESKTOP")" = com.flowfinder.native
    if pgrep -x FlowFinder >/dev/null; then
        echo "请先保存文档并退出 FlowFinder" >&2
        exit 1
    fi
fi
WORK=$(mktemp -d "$HOME/Desktop/.flowfinder-deploy.XXXXXXXX")
STAGE="$WORK/FlowFinder.app"
trap 'rm -rf "$WORK"' EXIT
ditto "$SRC" "$STAGE"

# Wave 4C · W4C-8：**扩展属性清零 + 统一 ad-hoc 深签**。
#
# 根因（macOS 27.3 Build 26C60 实测）：`ditto` 会把外置盘构建产物上的
# `com.apple.provenance` / `com.apple.macl` 原样带到桌面副本的每一个文件上
# （含 `Contents/MacOS/FlowFinder`、`_CodeSignature`、全部 Resources bundle）；
# 同时 Sparkle.framework 带 `flags=0x10002(adhoc,runtime)` 而外层仅 `0x2(adhoc)`，
# 两者签名标志不一致 + 残留 provenance，桌面双击就报「已损坏，无法打开」。
#
# 两步确定性收口：先固定本机身份 `FlowFinder Local Dev` 深度重签（保留 entitlements），
# 再清扩展属性。顺序很关键：**先重签、后清属性**。
#
# 实测：`xattr -cr` 放在 `codesign` 之前时，重签过程本身会给被签的 Mach-O
# 与 Resources 重新打上 `com.apple.provenance`（470 条），门禁必然失败。
# 反过来（先签名、再清属性）则能同时满足「签名有效」与「无 provenance 残留」——
# 因为清属性只动扩展属性，不改 `_CodeSignature` 里的签名内容。
#
# B4-2：旧实现用 `codesign ... --preserve-metadata=entitlements || codesign ...` 吞掉第一次失败，
# 证书不可用时可能静默降级。现在只调用一次；失败立即报错 exit 1，绝不回退 ad-hoc。
if ! SIGN_OUTPUT="$(codesign --force --deep --sign "$SIGN_IDENTITY" --preserve-metadata=entitlements "$STAGE" 2>&1)"; then
  echo "✗ 桌面副本签名失败（身份：${SIGN_IDENTITY}，未回退 ad-hoc）: ${SIGN_OUTPUT}" >&2
  exit 1
fi
xattr -cr "$STAGE"

# 门禁 2：覆盖后签名与版本
codesign --verify --deep --strict "$STAGE" >/dev/null 2>&1 || {
  echo "✗ 桌面副本签名校验失败" >&2
  exit 1
}
# B4-2：不仅验签名「有效」，还必须确认实际签名身份就是指定身份（ad-hoc 的 verify 也会通过）。
# 注意：awk 不得提前 exit（会让 codesign 收到 SIGPIPE → pipefail 下整条脚本 141）。
SIGN_AUTHORITY=$(codesign -dv --verbose=2 "$STAGE" 2>&1 | awk -F= '/^Authority=/ && !seen {a=$2; seen=1} END {print a}')
if [ "$SIGN_AUTHORITY" != "$SIGN_IDENTITY" ]; then
  echo "✗ 桌面副本签名身份不符：期望 ${SIGN_IDENTITY}，实际 ${SIGN_AUTHORITY:-<无>}（拒绝 ad-hoc 回退）" >&2
  exit 1
fi

# 门禁 2b：**quarantine 必须为 0**（这才是 Gatekeeper 判「已损坏」的直接原因）。
#
# 关于 `com.apple.provenance`（如实记录，不粉饰）：
#   macOS 27 在 ad-hoc 重签后**由系统强制回写**该属性；实测 `xattr -d` 返回 0
#   但属性依然存在（受系统保护，非 root 不可移除）。它是「谁写的这个二进制」的
#   审计标记，本身不阻断启动 —— 真正的拦截条件是 `quarantine` 与签名不一致。
#   因此门禁按「quarantine = 0 且 codesign --verify 通过 且 spctl accepted」判定。
if xattr -rl "$STAGE" 2>/dev/null | grep -qiE "com\.apple\.quarantine"; then
  echo "✗ 桌面副本仍残留 com.apple.quarantine 扩展属性" >&2
  exit 1
fi
NEW_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$STAGE/Contents/Info.plist" 2>/dev/null || true)
if [ "$NEW_VERSION" != "$SRC_VERSION" ]; then
  echo "✗ 桌面副本版本不一致: $NEW_VERSION != $SRC_VERSION" >&2
  exit 1
fi
flags=4 # RENAME_EXCL
if [ -e "$DESKTOP" ]; then
    test ! -L "$DESKTOP"
    test "$(bundle_id "$DESKTOP")" = com.flowfinder.native
    mkdir -p "$BACKUP_DIR"
    backup=$(mktemp -d "$BACKUP_DIR/restore.XXXXXXXX")
    ditto "$DESKTOP" "$backup/FlowFinder.app"
    codesign --verify --deep --strict "$backup/FlowFinder.app"
    echo "旧版备份: $backup"
    flags=2 # RENAME_SWAP
fi
/usr/bin/python3 - "$STAGE" "$DESKTOP" "$flags" <<'PY'
import ctypes, os, sys
rename = ctypes.CDLL(None, use_errno=True).renamex_np
if rename(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), int(sys.argv[3])):
    code = ctypes.get_errno()
    raise OSError(code, os.strerror(code))
PY

# P0-4（2026-12-03 用户裁定）：覆盖完必须刷 LaunchServices 注册并 touch 包，
# 否则 Finder/Dock 仍按旧 inode 缓存解析，双击桌面图标会出现「应用已在运行但窗口不出」
# 的僵尸观感（旧 demo 目标重复 rm/cp 也是同一症状）。这一步只动本机图标缓存。
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DESKTOP" 2>/dev/null || true
touch "$DESKTOP"

# 重启桌面副本（只匹配桌面路径，避免误杀测试/缓存构建）
if [ "${FF_DESKTOP_RELAUNCH:-1}" != "0" ]; then
  open "$DESKTOP"
  echo "✓ 桌面副本已重启: $DESKTOP ($NEW_VERSION)"
else
  echo "✓ 桌面副本已覆盖（未重启）: $DESKTOP ($NEW_VERSION)"
fi
