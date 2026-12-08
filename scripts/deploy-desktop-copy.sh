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

# 门禁 2：覆盖后签名与版本
codesign --verify --deep --strict "$DESKTOP" >/dev/null 2>&1 || {
  echo "✗ 桌面副本签名校验失败" >&2
  exit 1
}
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
