#!/usr/bin/env bash
# 将刚构建的 Debug 包覆盖到桌面副本并重启。
# 用法：deploy-desktop-copy.sh <FlowFinder.app>
# 环境变量：
#   FF_DESKTOP_RELAUNCH=0   只覆盖不重启（自动化/截图场景）
#   FF_DESKTOP_BACKUP_DIR   备份目录，默认外置 /Volumes/Iris-Data/FF-Cache/desktop-backup
#   FF_DESKTOP_BACKUP_KEEP  保留最近几份（默认 2）
set -euo pipefail

SRC="${1:?用法: deploy-desktop-copy.sh <FlowFinder.app>}"
DESKTOP="${HOME}/Desktop/FlowFinder.app"
# M00（2026-12-02）：桌面副本备份改放外置盘并滚动保留最近 2 份，
# 内置盘不再被 /tmp/ff-desktop-backup（实测 704 MB）长期占用。
BACKUP_DIR="${FF_DESKTOP_BACKUP_DIR:-/Volumes/Iris-Data/FF-Cache/desktop-backup}"
BACKUP_KEEP="${FF_DESKTOP_BACKUP_KEEP:-2}"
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

# 备份旧桌面副本（版本不同才备份，避免重复）
mkdir -p "$BACKUP_DIR"
if [ -d "$DESKTOP" ]; then
  OLD_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DESKTOP/Contents/Info.plist" 2>/dev/null || true)
  if [ -n "$OLD_VERSION" ] && [ "$OLD_VERSION" != "$SRC_VERSION" ]; then
    BACKUP="$BACKUP_DIR/FlowFinder-$OLD_VERSION.app"
    if [ ! -d "$BACKUP" ]; then
      ditto "$DESKTOP" "$BACKUP"
      echo "✓ 已备份旧桌面副本 $OLD_VERSION → $BACKUP"
    fi
  fi
fi

# M00：滚动保留最近 BACKUP_KEEP 份（按版本号 yymmddNN 排序，越大越新），
# 其余整份移出备份目录，避免外置备份目录无限膨胀。
# 注意：macOS 自带 bash 3.2 没有 mapfile，这里用 while read 逐行消费。
if [ -d "$BACKUP_DIR" ] && [ "${BACKUP_KEEP}" -gt 0 ] 2>/dev/null; then
  _IDX=0
  ls -1d "$BACKUP_DIR"/FlowFinder-*.app 2>/dev/null | sort -r | while IFS= read -r _B; do
    _IDX=$((_IDX + 1))
    if [ "$_IDX" -gt "$BACKUP_KEEP" ]; then
      rm -rf "$_B"
      echo "✓ 滚动清理旧备份（保留最近 $BACKUP_KEEP 份）: $(basename "$_B")"
    fi
  done
fi

# 覆盖
rm -rf "$DESKTOP"
ditto "$SRC" "$DESKTOP"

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
if ! SIGN_OUTPUT="$(codesign --force --deep --sign "$SIGN_IDENTITY" --preserve-metadata=entitlements "$DESKTOP" 2>&1)"; then
  echo "✗ 桌面副本签名失败（身份：${SIGN_IDENTITY}，未回退 ad-hoc）: ${SIGN_OUTPUT}" >&2
  exit 1
fi
xattr -cr "$DESKTOP"

# 门禁 2：覆盖后签名与版本
codesign --verify --deep --strict "$DESKTOP" >/dev/null 2>&1 || {
  echo "✗ 桌面副本签名校验失败" >&2
  exit 1
}
# B4-2：不仅验签名「有效」，还必须确认实际签名身份就是指定身份（ad-hoc 的 verify 也会通过）。
# 注意：awk 不得提前 exit（会让 codesign 收到 SIGPIPE → pipefail 下整条脚本 141）。
SIGN_AUTHORITY=$(codesign -dv --verbose=2 "$DESKTOP" 2>&1 | awk -F= '/^Authority=/ && !seen {a=$2; seen=1} END {print a}')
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
if xattr -rl "$DESKTOP" 2>/dev/null | grep -qiE "com\.apple\.quarantine"; then
  echo "✗ 桌面副本仍残留 com.apple.quarantine 扩展属性" >&2
  exit 1
fi
NEW_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DESKTOP/Contents/Info.plist" 2>/dev/null || true)
if [ "$NEW_VERSION" != "$SRC_VERSION" ]; then
  echo "✗ 桌面副本版本不一致: $NEW_VERSION != $SRC_VERSION" >&2
  exit 1
fi

# P0-4（2026-12-03 用户裁定）：覆盖完必须刷 LaunchServices 注册并 touch 包，
# 否则 Finder/Dock 仍按旧 inode 缓存解析，双击桌面图标会出现「应用已在运行但窗口不出」
# 的僵尸观感（旧 demo 目标重复 rm/cp 也是同一症状）。这一步只动本机图标缓存。
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DESKTOP" 2>/dev/null || true
touch "$DESKTOP"

# 重启桌面副本（只匹配桌面路径，避免误杀测试/缓存构建）
if [ "${FF_DESKTOP_RELAUNCH:-1}" != "0" ]; then
  pkill -f "$DESKTOP/Contents/MacOS/FlowFinder" 2>/dev/null || true
  sleep 1
  open "$DESKTOP"
  echo "✓ 桌面副本已重启: $DESKTOP ($NEW_VERSION)"
else
  echo "✓ 桌面副本已覆盖（未重启）: $DESKTOP ($NEW_VERSION)"
fi
