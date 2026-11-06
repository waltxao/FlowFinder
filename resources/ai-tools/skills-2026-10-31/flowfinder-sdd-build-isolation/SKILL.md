---
name: flowfinder-sdd-build-isolation
description: "FlowFinder（flowfinder-native）在 SDD/子代理多任务实施中的构建与测试隔离：迭代只用 xcodebuild（-target + SYMROOT/OBJROOT），禁用 make build（会递增构建号、覆盖并重启 ~/Desktop/FlowFinder.app）与 make swift-test（含 pkill -f \"MacOS/FlowFinder\"，会杀用户实例）；新 app 源码注册 app target、新测试注册 test target，并以构建 + 聚焦测试证明；仓库位于 /Volumes 且 TCC 阻塞时先原位限时跑全量，卡在 open() 或 TCC 弹窗再改用同源码 /tmp 镜像并标注证据；只有用户明确选择真机验收才 make build 并跑五项真机复核；本地按任务 commit 仅在用户一次性授权内执行，不 push。Use when dispatching FlowFinder implementer/reviewer subagents, writing per-task build/test constraints, verifying task reports, or deciding when to run make build or the full suite. 触发词：SDD、子代理、任务隔离、make build、make swift-test、pkill、pbxproj、target 注册、/tmp 镜像、TCC、五项真机。"
---

# FlowFinder SDD 构建/测试隔离

## 适用与不适用

适用：

- 在 `flowfinder-native/` 内按 SDD / 子代理驱动开发执行多任务（实现 → 审查 → 修复）。
- 为实现者/审查者写全局约束，或核对任务报告里的构建、测试、提交声明。
- 决定何时跑聚焦测试、原位全量、`/tmp` 镜像与真机验收。

不适用：

| 需求 | 改用 |
|---|---|
| UI 截图、窗口几何、AX 真机审计 | `macos-app-ui-verification` / `flowfinder-live-ui-regression` |
| 台账与 HANDOVER 的同步写法 | `flowfinder-docs-sync` |
| 单纯部署桌面副本 | 仓库内归档 `resources/ai-tools/skills-2026-10-23/flowfinder-desktop-copy-deploy/`，或按本 Skill 的真机门 |

## 铁律

1. **迭代期禁用 `make build`。** 它会先 `bump-version.sh` 递增构建号，再覆盖并重启 `~/Desktop/FlowFinder.app`。
2. **永不运行 `make swift-test`。** `Makefile:124-132` 的 `swift-test` 含 `pkill -f "MacOS/FlowFinder"`，会结束用户正在用的桌面副本或缓存构建实例。
3. **迭代构建只用 `xcodebuild -target FlowFinder`**，产物写 `~/Library/Caches/FlowFinderBuild/`，不部署。
4. **新文件按归属注册。** app 源文件进 `FlowFinder` target，测试文件进 `FlowFinderTests` target；不把 app 源码编进两个 target。用 app 构建 + 聚焦测试实际跑到来证明。
5. **测试 home 固定 `/tmp/flowfinder-test-home`。** 先跑聚焦；全量先原位限时，卡在 `open()` 或 TCC 弹窗再改 `/tmp` 镜像；镜像必须同源码、同 `project.pbxproj`，`diff -r --brief` 为空。
6. **不代点 TCC。** 出现「FlowFinder 想访问「文稿」文件夹中的文件」等系统弹窗，立即停止并记 Blocked，请用户处理。
7. **本地 commit 只在用户一次性授权内执行。** 不 push；每个任务只提交该任务的文件；没有授权就留在工作区并报告。
8. **真机验收必须由用户明确选择。** 只有此时才允许 `make build`；它会递增构建号、覆盖/重启桌面副本，并需要重新授权 TCC。
9. **没有证据不写「已完成」。** 报告必须含命令、退出状态、测试计数、diff 范围和未验项；`FF_DESKTOP_RELAUNCH=0` 只跳过重启，不等于隔离。

## 任务开始前

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native
git branch --show-current
git rev-parse --short HEAD
git status --short | wc -l
git log -1 --format='%h %ad %s' --date=short
pgrep -fl "FlowFinder.app/Contents/MacOS/FlowFinder" || true
```

记录分支、HEAD、未提交条数、运行中的 FlowFinder PID 与完整路径。确认三件事：

- 用户是否授权本轮本地 commit；
- 本任务是否允许 `make build`（默认不允许）；
- 任务文件清单与每个新文件的 target 归属。

如果 `pgrep` 显示 `~/Desktop/FlowFinder.app/...`，后续任何测试都不得按进程名杀它。

## 注入实现子代理的约束块

把下面整段放进实现者的 prompt；审查者也用同一组约束核对。

```text
Global constraints (FlowFinder SDD task):
- Do NOT run `make build`: it bumps the build number, overwrites and restarts ~/Desktop/FlowFinder.app.
- Do NOT run `make swift-test`: it contains `pkill -f "MacOS/FlowFinder"` and kills the user's running app.
- Iteration build: use xcodebuild -target FlowFinder with SYMROOT/OBJROOT under ~/Library/Caches/FlowFinderBuild. No desktop deploy.
- Tests: focused first with xcodebuild test -only-testing:...; test home is /tmp/flowfinder-test-home.
- New app sources go in the FlowFinder target; new tests go in the FlowFinderTests target. Never compile app sources into both. Prove registration with BUILD SUCCEEDED and a focused test that runs the new class.
- TDD: failing test first (RED), implement, pass (GREEN). Record the commands and counts.
- Do NOT click TCC dialogs. If one appears, stop and report Blocked.
- Do NOT push. Local commit is allowed only if the controller explicitly authorized it for this run; commit only this task's files.
- If the in-repo full suite hangs in open() or behind a TCC prompt, stop it and use the identical-source /tmp mirror; mark the evidence.
- Report: status, commit, exact commands, test counts, files changed, registration proof, concerns, unverified items.
```

## 迭代构建

```bash
xcodebuild -project FlowFinder/FlowFinder.xcodeproj -target FlowFinder \
  SYMROOT="$HOME/Library/Caches/FlowFinderBuild/Products" \
  OBJROOT="$HOME/Library/Caches/FlowFinderBuild/Intermediates" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  -configuration Debug build
```

要求看到 `** BUILD SUCCEEDED **`。`-target` 模式不接受 `-derivedDataPath`；不要混用 `-scheme` 的派生数据参数。

## 测试

### 聚焦测试

```bash
mkdir -p /tmp/flowfinder-test-home/Desktop /tmp/flowfinder-test-home/Documents
xcodebuild test -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/flowfinder-xctest-derived \
  -only-testing:FlowFinderTests/<TestClass> \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
```

先从新测试类开始；修复后至少补跑受影响的回归类。只跑聚焦时，报告写「聚焦 N 条」，不要写「全量通过」。

### 全量：原位优先，镜像兜底

1. 原位跑并保存日志。全量正常约 50 秒（本次 B0 实测 49–52 秒）；超过 5 分钟没有新输出或停在单个测试，用 `sample <pid>` 看主线程是否卡在 `open()`。
2. 出现 TCC 弹窗、`open()` 阻塞或仓库卷 I/O 挂起：只按完整路径停止测试宿主，不按进程名批量 `pkill`；**不要点 TCC**。
3. 建 `/tmp` 镜像：
   - 同步 `FlowFinder/FlowFinder/`、`FlowFinder/Tests/`、`FlowFinder/FlowFinder.xcodeproj/project.pbxproj`；
   - 桩掉镜像内的 Rust 构建阶段（仓库根 `scripts` 目录下的 `build-rust.sh` 直接 `exit 0`，使用预编译 `libflowfinder_core.dylib`）；
   - 复制 `rust-core/include`；
   - `diff -r --brief` 核对上述源码/测试/pbxproj 与仓库一致，且桩文件没有被覆盖。
4. 在镜像内跑同一条 `xcodebuild test`，记录 `Executed N tests` 与 `TEST SUCCEEDED`。
5. 报告必须写「原位被 TCC/外置卷阻塞；全量证据来自同源码 /tmp 镜像」，不能只写「全量通过」。

Rust-only 任务只跑 `cd rust-core && cargo test`，不触发 Swift 构建，也不跑 `make build`。若 Rust 改动需要被 app 链接，先按仓库 `build-rust.sh` 重建 core，再跑 `xcodebuild`；不要让 app 静默链接旧 dylib。

## 任务收口复核

审查者不要只读实现者自述。逐项核对：

| 检查 | 命令或证据 |
|---|---|
| diff 范围 | `git diff --stat <base>..HEAD`，文件清单与任务一致 |
| pbxproj | 只出现注册接线；app 文件在 app target，测试文件在 test target |
| 构建 | 日志有 `** BUILD SUCCEEDED **` |
| 测试 | 聚焦类实际执行；全量有 `Executed N tests` 与 `0 failures`，或明确标镜像/未跑 |
| 禁用命令 | 检查实现者报告中的实际命令清单与运行日志；把 `make build`/`make swift-test` 当已执行命令时才判违规，引用规则文本不算 |
| 桌面副本 | `pgrep -fl "FlowFinder.app/Contents/MacOS/FlowFinder"` 的 PID/路径未被替换 |
| 提交 | `git log --oneline <base>..HEAD` 只含任务提交；未 push |
| 未验项 | 与报告一致，没有把镜像证据写成真机证据 |

## 真机验收门

只有用户明确选择「真机验收」才进入；用户说「继续」「好了吗」不等于授权。

1. 请用户处理 TCC；不代点。
2. 跑全量（原位；若卡住按上一节处理）。
3. 经用户明确授权后执行 `make build`。它会递增构建号、备份旧桌面副本到 `/tmp/ff-desktop-backup/`、覆盖并重启 `~/Desktop/FlowFinder.app`，并可能再次触发 TCC。
4. 跑五项真机复核。
5. 按 `flowfinder-docs-sync` 同步台账与 HANDOVER；只写当轮实测数字。

用户拒绝真机时，五项全部标「未验」，用聚焦 + 镜像证据收口，不写「已完成」。

## 五项真机复核

1. `AI 生图` 首开无超时。
2. 双栏切换窗口不出屏（记录窗口 geometry，确认 `x + w` 在屏幕内）。
3. 复制后修改目标再撤销 → 目标保留（记录目标文件仍存在且内容未变）。
4. 双→单两标签都在，且当前标签是最近使用。
5. 连续 20 次单/双切换，线程数稳定（记录前后线程数）。

每项都要有截图、窗口几何、线程数或明确失败证据；没有就写「未验」。

## 失败模式

| 现象 | 根因 | 处理 |
|---|---|---|
| 测试跑到一半用户 App 消失 | 运行了 `make swift-test`，`pkill -f "MacOS/FlowFinder"` | 立即停止；改为直接 `xcodebuild test`；检查桌面副本 PID |
| 桌面副本被替换/重启 | 运行了 `make build` | 停止迭代；用 `xcodebuild` 重建；真机验收才允许 `make build` |
| `FF_DESKTOP_RELAUNCH=0` 后仍被覆盖 | 该变量只跳过重启，不跳过 `rm -rf`/`ditto` | 不要把 `make build` 当隔离手段 |
| 全量卡在 `open()`，屏幕有 TCC 弹窗 | 仓库在 `/Volumes` 且 TCC 未授权 | 停止测试宿主，不点弹窗，改同源码 `/tmp` 镜像并标注 |
| 镜像里测试找不到新类 | `project.pbxproj` 未同步或 target 未注册 | 同步 pbxproj；核对 app/test target；重跑聚焦 |
| app 构建成功但测试找不到类型 | 新测试未进 test target | 注册 test target；用 `-only-testing` 实际跑到来证明 |
| 报告称全量通过但没有 `Executed` 行 | 只跑了聚焦或构建失败 | 标 `BUILD-OR-SETUP-FAILURE`；补跑或如实写未跑 |
| commit 夹带无关文件或 push | 越权 | 停止；报告实际提交范围；未经授权不 push |

## 完成检查清单

- [ ] 迭代期没有运行 `make build` 或 `make swift-test`
- [ ] app 构建命令、产物路径、`BUILD SUCCEEDED` 已记录
- [ ] 新 app 文件在 app target，新测试在 test target，并有聚焦测试证明
- [ ] 测试 home 为 `/tmp/flowfinder-test-home`
- [ ] 全量有 `Executed N tests` 与 `0 failures`，或明确标注原位阻塞/镜像证据
- [ ] 没有代点 TCC；Blocked 项已写清
- [ ] 本地 commit 有一次性授权、只含任务文件、未 push
- [ ] 真机五项逐项有证据，或明确标「未验」
- [ ] 台账与 HANDOVER 已按 `flowfinder-docs-sync` 同步（若进入验收/收口）
- [ ] 报告没有把「构建成功」写成「功能已验证」

## 相关技能

- `flowfinder-docs-sync`：台账、HANDOVER、SPEC/PLAN/CHANGELOG 的同步写法。它 Step 1 列了 `make build`/`make swift-test`；在 SDD 任务循环中**以本 Skill 为准**：`make swift-test` 永不用，`make build` 只在真机验收。
- `flowfinder-live-ui-regression`：真机导航回归、TCC 处理、禁止 `make swift-test` 的安全红线。
- `macos-app-ui-verification`：窗口截图、AX、像素测量。

## 来源与未验

- 来源会话：`0f8980f7-74b8-43b3-969e-8c06b2d8dc7c`（2026-10-26 至 2026-10-27，FlowFinder B0 的 SDD 实施）。
- 已验证：Makefile 的 `build`/`swift-test` 行为、Task 1 的迭代构建、Task 2/3 的原位阻塞与 `/tmp` 镜像、Task 1 的 target 注册证明、用户选择真机验收。
- 未验证：截至取证时，Task 6 的五项真机复核尚未执行；本 Skill 只固化流程与清单，不宣称这五项已通过。
