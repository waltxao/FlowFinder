---
name: feature-branch-github-release
description: "从功能分支发布 GitHub Release 并验证发布结果：用 --target 锁定提交、快进默认分支让 GitHub README 生效、核对 tag/分支指向、prerelease、资产与 sha256、Release notes 自检口径和公开仓库隐私，并在提交前还原被构建改写的预编译库。用于 gh release create 从非默认分支发版、GitHub 首页 README 或 Releases 页面未更新、tag 被指到 main、打包改写 .a/.dylib、或发布后需要复核时；版本号递增与戳记走 iteration-build-version-stamp。"
---

# Feature Branch GitHub Release

在功能分支上发版时，`gh release create` 默认把新 tag 打在仓库默认分支（通常是 `main`），而不是当前分支。本技能用显式 `--target` 固定提交，同步默认分支使 GitHub 首页 README 生效，并在发布后逐项核对 tag、资产和校验和；同时拦截打包脚本对仓库内预编译库的意外改写。只推送功能分支不等于发布完成。

## 核心规则

1. 永远带 `--target <40 位 SHA>` 创建 Release；不要依赖当前分支或默认分支。
2. `--target` 只影响**新建** tag；tag 已存在时它不会移动 tag。
3. tag 和 Release 是共享状态：创建、改指、覆盖资产、删除前都要用户确认。
4. 命令成功 ≠ 发布正确：每次创建后立即回读 tag SHA、资产与校验和。
5. 打包后再提交：先识别并还原构建改写的 tracked 文件（`.a`、`.dylib`、生成物）。
6. 文档只写最终产物与实测数字，并在创建 Release 前提交，避免 tag 落在文档提交之前。
7. 推送功能分支不会更新 GitHub 首页 README，也不会产生新 Release；发布完成的判据是「默认分支已含发布提交 + Release 已创建/更新 + 页面可验证」。
8. 公开仓库只提交明确列出的文件；审计截图、临时探测文件、含个人文件名的证据默认不入库。

## 参数

开始前记录并让用户确认：

| 参数 | 示例 | 说明 |
| --- | --- | --- |
| `REPO` | `owner/repo` | 用 `gh repo view` 取 |
| `BRANCH` | `feat/v0.9-overhaul` | 当前功能分支 |
| `DEFAULT_BRANCH` | `main` | 用 `gh repo view --json defaultBranchRef` 取 |
| `TAG` | `v0.8.0-b1` | 远端 tag 名 |
| `VERSION` | `0.8.0-26102209` | 产物内版本戳 |
| `ASSETS` | dmg / zip / sha256 | 发布资产清单 |
| `PRERELEASE` | `true` | Beta 必须为 true |

tag 名与资产文件名不必相同，但版本前缀必须能对上；先看仓库既有 Release 命名再决定。版本号未定或需要递增时，先走 `iteration-build-version-stamp`。

## 工作流

### 1. 固定源提交

```bash
REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner)
BRANCH=$(git rev-parse --abbrev-ref HEAD)
DEFAULT_BRANCH=$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)
SRC_SHA=$(git rev-parse HEAD)
gh auth status
git status --porcelain
git ls-remote origin "refs/heads/$BRANCH"
git fetch origin "$DEFAULT_BRANCH"
git rev-list --left-right --count "origin/$DEFAULT_BRANCH...$SRC_SHA"
```

- 远端功能分支头必须等于 `SRC_SHA`；不一致先推送（需确认）。
- 最后一行是「默认分支独有 / 功能分支领先」的提交数。右侧大于 0 时，GitHub 首页 README 仍是默认分支上的旧版，需按第 5 步快进；不要因为功能分支已推送就认为首页会更新。
- 检查 tag 是否已存在：

```bash
git ls-remote --tags origin "refs/tags/$TAG"
```

有输出就停止：`--target` 不会移动已有 tag。改走 `gh release edit` / `gh release upload --clobber`，或经确认后删除重建。

### 2. 打包，立即识别构建改写

```bash
git status --porcelain > /tmp/release-pre-build.status
# 运行项目打包脚本，例如 make beta / scripts/package-beta.sh
git status --porcelain > /tmp/release-post-build.status
git diff --name-only
```

逐项判断新增改动：

- 版本文件、CHANGELOG、发布说明：预期的源码改动，提交。
- 预编译库（`*.a`、`*.dylib`）、DerivedData、生成资源：构建副产物，还原。
- 不确定时看该文件最近一次提交与 `git diff --stat`，不要整目录回滚。

```bash
git restore -- path/to/libfoo.a path/to/libfoo.dylib
git status --porcelain
```

只还原构建改写的具体路径；禁止 `git checkout .` / `git reset --hard`。若预编译库本来就该随本轮更新，则提交它并在报告中说明，不能悄悄留在工作区。

### 3. 核对产物再发布

```bash
APP=/path/to/Final.app
DIST=/path/to/dist
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$APP"
( cd "$DIST" && shasum -a 256 App.dmg App.zip > App.sha256 )
( cd "$DIST" && shasum -a 256 -c App.sha256 )
```

- 资产名、版本戳、tag 三者要能对应。
- 若自检只在 `#if DEBUG` 下编译，Release 构建里没有自检日志属预期：记录「Release 自检 N/A」，用 Debug 构建的测试结果和最终产物的版本/签名作证据；不要把这种情况写成「自检失败」，也不要把 Debug 数字冒充 Release 自检。
- 带更新检查的应用，发布说明需包含完整版本戳；否则应用识别不到新版本。

### 4. 文档先提交，再取最终 SHA

发布状态、版本、测试数字写进台账/交接/CHANGELOG/README 后，先做公开仓库隐私检查，再提交：

```bash
gh repo view "$REPO" --json visibility -q .visibility
git status --porcelain
git diff --cached --name-only
```

仓库为 `PUBLIC` 时：

- 不提交审计截图/录屏（常含个人文件名、桌面内容、绝对路径）、临时探测文件、未整理的 AUDIT/SPEC 草稿、旧交接文案。
- 只 `git add` 明确列出的文件；禁止 `git add -A` / `git add .`。
- 大目录先看体积（`du -sh <dir>`）；证据留在本地，报告里写明「未入库」。

```bash
git add README.md CHANGELOG.md docs/
git commit -m "docs: 记录 $TAG 发布"
git push origin "$BRANCH"   # 需确认
SRC_SHA=$(git rev-parse HEAD)
git ls-remote origin "refs/heads/$BRANCH"
git show "HEAD:README.md" | grep -F "$TAG"
```

这样 tag 指向的提交包含发布文档和 README。若先发 Release 再补文档，tag 会停在文档提交之前，只能经确认后将 tag 改指到新提交（见第 7 步）。

### 5. 快进默认分支

GitHub 仓库首页渲染默认分支上的 README；只更新功能分支时，网页看不到新版本。确认可快进后再推送：

```bash
git merge-base --is-ancestor "origin/$DEFAULT_BRANCH" "$SRC_SHA" && echo "fast-forward OK"
git push origin "$SRC_SHA:refs/heads/$DEFAULT_BRANCH"   # 需确认
git fetch origin "$DEFAULT_BRANCH"
git show "origin/$DEFAULT_BRANCH:README.md" | grep -F "$TAG"
```

- 推送默认分支是共享状态，会改变 GitHub 首页，执行前必须确认。
- 不是 ancestor（默认分支已分叉）或被保护规则拒绝时停止并报告；由用户决定合并或走 PR，禁止对默认分支 `--force`。
- 走 PR 也可以，但发布完成前默认分支必须包含 `SRC_SHA`，否则首页与 Release 对不上。

### 6. 创建 Release

```bash
DIST=/path/to/dist
gh release create "$TAG" \
  --target "$SRC_SHA" \
  --title "App $TAG" \
  --notes-file /tmp/release-notes.md \
  --prerelease \
  "$DIST/App.dmg" "$DIST/App.zip" "$DIST/App.sha256"
```

- `--target` 用完整 SHA，不用分支名。
- Beta 加 `--prerelease`；稳定版不要加。
- 资产路径逐个列出，避免 glob 把无关文件带上。
- notes 必须含完整版本戳、资产名与校验和，以及自检口径：「Debug 构建实测；Release 构建不含 `#if DEBUG` 自检 / N/A」。不要把 Debug 数字写成 Release 自检。
- 用户只说「推送到 GitHub / 更新 README」时，本次是否发 Release 需要确认；只推分支不会产生新 Release。
- 创建成功后 tag 只存在于远端；本地 `git rev-parse "$TAG"` 可能报 `unknown revision`，这是未 fetch，不是 tag 没建。

### 7. 立即核对并修正 tag 指向

```bash
gh api "repos/$REPO/commits/$TAG" --jq .sha
git ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}"
```

两者都必须解析到 `SRC_SHA`。annotated tag 的 `^{}` 才是 commit；轻量 tag 只有第一行。

`gh api` 偶发 `net/http: TLS handshake timeout`：重试 1–2 次；仍失败用 `git ls-remote` 兜底（tag ref 与 `^{}` 均指向 `SRC_SHA` 即可），并在报告中注明结果来自 `ls-remote`。

发布当刻还要核对默认分支、功能分支、tag 三者一致：

```bash
git ls-remote origin "refs/heads/$DEFAULT_BRANCH" "refs/heads/$BRANCH" "refs/tags/$TAG"
```

后续文档提交可以继续前移分支、tag 保持不动；「三者同 SHA」只是发布当刻的断言，不是永久状态。

若指向 `main`（常见根因：漏了 `--target`），经用户确认后改指：

```bash
gh api --method PATCH "repos/$REPO/git/refs/tags/$TAG" \
  -f sha="$SRC_SHA" -F force=true
git fetch --tags --force
```

改完重跑本节校验。`gh release view` 里的 `targetCommitish` 是创建时记录，PATCH tag 后可能仍显示 `main`；以 tag 实际指向的 commit 为准。tag 保护规则拒绝更新时停止并报告，不要删除 Release 绕过。

### 8. 核对 Release 元数据与资产

```bash
gh release view "$TAG" \
  --json tagName,isDraft,isPrerelease,targetCommitish,assets \
  --jq '{tag:.tagName,draft:.isDraft,prerelease:.isPrerelease,target:.targetCommitish,
         assets:[.assets[]|{name,size}]}'
gh release view "$TAG" --json body --jq .body
```

逐项确认：

- `isPrerelease` 与发布通道一致，稳定版不得误标 prerelease。
- `isDraft=false`。
- 资产数量、文件名、大小与本地产物一致，大小不为 0。
- 回读 `body`，确认 notes 含版本戳与「Debug 自检 / Release N/A」口径。

下载已上传副本并校验，防止上传损坏：

```bash
rm -rf /tmp/release-check && mkdir -p /tmp/release-check
gh release download "$TAG" --dir /tmp/release-check
cd /tmp/release-check && shasum -a 256 -c ./*.sha256
```

macOS 默认没有 `sha256sum`，用 `shasum -a 256 -c`。校验文件的条目必须只写文件名，不能带本地路径前缀。

不通过时：先重下确认不是传输问题；仍不一致则重新生成校验和并 `gh release upload "$TAG" <file> --clobber`（需确认），不要用下载到的坏文件反推校验和。

### 9. 收口报告

报告必须包含实测输出，而不是「已发布」四个字：

- Release URL、tag、`gh api .../commits/$TAG` 的 SHA、本地 `HEAD`。
- 默认分支名与 HEAD SHA；`git show "origin/$DEFAULT_BRANCH:README.md"` 已含新 tag。
- prerelease/draft 状态、资产名与字节数。
- `shasum` 校验结果。
- Release notes 的自检口径。
- 工作区是否干净；被还原的构建改写文件。
- 未入库的本地证据（截图、临时文件）清单。
- 文档提交 SHA；分支与默认分支是否已推送。

## 失败模式

| 现象 | 根因 | 正确处理 |
| --- | --- | --- |
| tag 指向 `main` | `gh release create` 未带 `--target` | PATCH tag ref 后重新校验 |
| GitHub 首页 README 仍旧 | 默认分支未包含发布提交；README 只改了功能分支 | 先查 `origin/$DEFAULT_BRANCH`，确认后快进；不要先归因缓存 |
| 默认分支不能快进 / 推送被拒 | 已分叉或分支保护 | 停止并报告；由用户决定合并/PR，禁止 `--force` |
| `gh api .../commits/$TAG` 报 TLS handshake timeout | 网络瞬时失败 | 重试 1–2 次；用 `git ls-remote` 兜底并注明来源 |
| `git rev-parse TAG` 报 unknown revision | tag 只在远端，本地未 fetch | `git fetch --tags --force` |
| 加了 `--target` 但 tag 没动 | tag 已存在，`--target` 被忽略 | 先查 `ls-remote`；改走 edit/PATCH |
| `targetCommitish` 仍是 `main` | 它是创建时元数据 | 校验 tag 指向的 commit，不看该字段 |
| 校验和不匹配 | 上传损坏、文件名/路径不一致、产物被重建 | 重下核对；必要时重新上传并确认 |
| 发布后工作区有 `M *.a` / `M *.dylib` | 打包脚本重写了预编译库 | 提交前按路径还原 |
| Release 自检「失败」 | 自检被 `#if DEBUG` 编译掉 | 记录 N/A；用 Debug 测试 + 产物版本/签名 |
| Release notes 没写自检口径 | 直接套用 Debug 数字 | 回读 `body`，改成「Debug 实测 / Release N/A」 |
| 公开仓库出现个人截图/临时文件 | 用了 `git add -A` 或目录级 add | 不推送；从索引移除并保留本地，只 add 明确文件 |
| 资产数量不对 | glob 或遗漏校验和文件 | 显式列出每个资产并回读 assets |

## 确认门

执行前逐项获得用户确认：

- 推送分支、创建/编辑 Release、覆盖资产、修改或删除 tag。
- 快进/推送默认分支（会改变 GitHub 首页）。
- 本次是否创建/更新 Release（只推分支不会更新 Releases 页面）。
- 把审计截图、含个人信息的证据加入公开仓库。
- 任何 `--force`、`--clobber`、删除远端 tag/Release；对默认分支禁止 force push。
- 预编译库是提交还是还原。

只读核对（`gh release view`、`git ls-remote`、下载校验）不需要确认。

## 验证清单

- [ ] `SRC_SHA` 是预期的功能分支提交，且远端分支头一致。
- [ ] 创建前 `refs/tags/$TAG` 为空（新建）或已确认更新策略。
- [ ] `gh release create` 显式带 `--target "$SRC_SHA"`。
- [ ] `gh api repos/$REPO/commits/$TAG` 与 `git ls-remote` 均等于 `SRC_SHA`；超时时已重试或用 `ls-remote` 兜底并在报告注明。
- [ ] 发布当刻默认分支、功能分支、tag 指向同一 SHA。
- [ ] 默认分支已快进且包含 `SRC_SHA`；`git show "origin/$DEFAULT_BRANCH:README.md"` 含本次 `TAG`。
- [ ] `isPrerelease`、`isDraft` 正确。
- [ ] Release notes 含版本戳与「Debug 自检 / Release N/A」口径。
- [ ] 资产数量、名称、大小与本地一致。
- [ ] 下载后的 `shasum -a 256 -c` 全部 OK。
- [ ] 公开仓库未提交审计截图、临时文件或大文件。
- [ ] 工作区干净，预编译库未被误提交。
- [ ] 台账/交接/CHANGELOG 只写最终版本与实测数字。
- [ ] 报告含 URL、tag SHA、默认分支 SHA、资产、校验和、HEAD。

## 相关技能

- `iteration-build-version-stamp`：版本戳与构建号递增；本技能不重复实现。
- `flowfinder-docs-sync`：FlowFinder 仓库的台账/交接同步规则；其他项目按各自约定执行。
