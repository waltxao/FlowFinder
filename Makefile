# FlowFinder Native Build System
# ================================
# 一条命令覆盖日常：make build / make test / make demo / make beta

RUST_DIR := rust-core
SWIFT_DIR := FlowFinder
SCRIPT_DIR := scripts
XCODEPROJ := $(SWIFT_DIR)/FlowFinder.xcodeproj
BUILD_SCRIPT := $(SCRIPT_DIR)/build-rust.sh
SETUP_SCRIPT := $(SCRIPT_DIR)/setup.sh

export MACOSX_DEPLOYMENT_TARGET := 26.0

# ============================================================================
# M00（2026-12-02）· 构建缓存全部外置，内置盘只留运行期轻量产物
# ----------------------------------------------------------------------------
# 用户要求：开发缓存不再吃内置盘。统一外置根 FF_CACHE_ROOT，全部可用环境变量覆盖。
# 唯一例外是 XCTest 的**运行期**产物：外置卷上启动测试宿主会撞 dyld __open 停顿
# （证据见下方 XCTEST 段注释），所以编译仍在外置，运行前 rsync 到内置 /tmp 再跑。
# ============================================================================
FF_CACHE_ROOT ?= /Volumes/Iris-Data/FF-Cache
SPM_SOURCE_PACKAGES ?= $(FF_CACHE_ROOT)/SourcePackages
SPM_CACHE ?= $(FF_CACHE_ROOT)/SPMCache
XCTEST_BUILD_DERIVED ?= $(FF_CACHE_ROOT)/XCTestDerived
XCTEST_RUN_ROOT ?= /tmp/ff-xctest-run
CARGO_TARGET_DIR ?= $(FF_CACHE_ROOT)/rust-target
FF_DESKTOP_BACKUP_DIR ?= $(FF_CACHE_ROOT)/desktop-backup
export CARGO_TARGET_DIR
export FF_DESKTOP_BACKUP_DIR
# SwiftPM：克隆下来的依赖包与下载缓存都放外置，仓库/内置盘不再长 .build
SPM_ARGS := -clonedSourcePackagesDirPath $(SPM_SOURCE_PACKAGES) -packageCachePath $(SPM_CACHE)

# Xcode 开发者目录：优先 /Applications 下的 Xcode*.app，回退 xcode-select。
# 注意 XCTest 需要完整 Xcode，Command Line Tools 不含 xcodebuild 的测试能力。
XCODE_DEV_DIR := $(firstword $(wildcard /Applications/Xcode*.app/Contents/Developer))
ifeq ($(strip $(XCODE_DEV_DIR)),)
XCODE_DEV_DIR := $(shell xcode-select -p 2>/dev/null)
endif
export DEVELOPER_DIR := $(XCODE_DEV_DIR)

# 隔离的测试 home：避免宿主 App 扫描真实 ~/Desktop / ~/Documents
TEST_HOME := /tmp/flowfinder-test-home

# XCTest：**编译在外置盘，运行产物 rsync 到内置 /tmp**。
# 注意 5（2026-11-30 实测，反复复现）：测试宿主直接在外置卷的 DerivedData 里启动会
#   间歇性挂死，且挂死点有两处、都读外置卷上的产物文件：
#     a) dyld 载入 119 MB 的 FlowFinder.debug.dylib 时停在 __open 不动
#        （sample 栈顶 100% 落在 dyld::SyscallDelegate::mapFileReadOnly → __open）；
#     b) XCTest 给断言失败做符号化时停在 CoreSymbolication 的 read_t/fopen。
#   同一份产物用 rsync 拷到 /tmp 后，同一 -xctestrun 立刻 8/0 与 1441/0 全过；
#   在 /tmp 上跑的历史基线（G01–G11）也从未出现这类挂死。外置盘顺序读实测 2.8 GB/s、
#   open 60 个 .o 仅 0.01 s，所以不是盘慢，而是「可执行产物所在卷」这条路径上的偶发停顿。
#   结论（M00 2026-12-02 落地）：**编译缓存 XCTEST_BUILD_DERIVED 放外置盘**（不占内置盘），
#   运行前把 Build/Products 整体 rsync 到 XCTEST_RUN_ROOT 并把 .xctestrun 里的路径
#   改指向内置副本，再 test-without-building。内置盘占用降到约 250 MB 且随 /tmp 清理回收。
#   防弱模型预案：若改路径后 xcodebuild 报红，可回退 XCTEST_RUN_ROOT 用法，改用
#   XCTEST_DERIVED=<内置目录>（历史变量名仍被 scripts/swift-test.sh 兼容）。
XCTEST_DERIVED ?= $(XCTEST_BUILD_DERIVED)

# 构建产物根目录
# 注意 1：-target 模式不接受 -derivedDataPath（需 -scheme 才可用），改用 SYMROOT/OBJROOT
# 注意 2：SYMROOT 必须用绝对路径——xcodebuild 会以 $(SRCROOT) 为基准解析相对路径，
#         写成 build/Products 会落到 FlowFinder/build/Products 而不是仓库根
# 注意 3（2026-10-20 实测）：仓库放在外置卷（/Volumes/...）时，llbuild 的
#         BuildEngine 会卡在 condition_variable 上永不返回，xcodebuild 挂死——
#         现象是 "Building Swift (Debug)..." 之后几分钟无任何输出、无 swift-frontend 进程，
#         采样 SWBBuildService 可见主线程与全部 Lane 线程都停在 condition_variable::wait。
#         换到内置卷同一仓库立即 55 秒全新构建通过，因此默认产物目录放在仓库之外。
#         需要改回项目内：make DERIVED=$(CURDIR)/build build
# 注意 3b（2026-11-30 实测，用户要求开发缓存放外置盘）：产物目录改为与仓库同卷、
#         但在仓库之外：/Volumes/Iris-Data/FF-Cache/FlowFinderBuild。实测全新建
#         2m05s BUILD SUCCEEDED，Products 293 MB / Intermediates 1.1 GB，无 llbuild
#         死锁——死锁只发生在「项目内 build/」，同卷的项目外缓存目录是安全的。
#         临时改回内置卷：make DERIVED=$(HOME)/Library/Caches/FlowFinderBuild build
DERIVED ?= /Volumes/Iris-Data/FF-Cache/FlowFinderBuild
APP_DEBUG := $(DERIVED)/Products/Debug/FlowFinder.app
APP_RELEASE := $(DERIVED)/Products/Release/FlowFinder.app
DESKTOP_APP := $(HOME)/Desktop/FlowFinder.app

# 构建公共参数：稳定本地代码签名证书，arm64
#
# 批次 1（P0-1）：ad-hoc（`-`）签名每次重编都会改 CDHash，导致 macOS 的 TCC
# 授权（下载/桌面/外置卷）在每次构建后全部失效，用户被反复弹权限窗。
# 现在统一使用本机钥匙串里的稳定证书 `FlowFinder Local Dev`：证书不变 →
# 主体不变 → TCC 授权在重编后继续有效。可用 FF_SIGN_IDENTITY 覆盖。
FF_SIGN_IDENTITY ?= FlowFinder Local Dev
# 注意 4（2026-11-30 实测）：接入 SwiftPM 包后，clang 会同时收到 `-index-store-path`
#         与 SPM 的 `-I<Products>/Debug/include`；前者取到空值时会把后一个参数吞成自己的
#         值，于是报 `failed creating index directory failed to create directory
#         '-I.../include/v5/records': Read-only file system`（BUILD FAILED）。
#         命令行构建不需要索引库，直接关掉 COMPILER_INDEX_STORE_ENABLE 一次性消除。
XCB := xcodebuild -project $(XCODEPROJ) -target FlowFinder \
	SYMROOT=$(DERIVED)/Products OBJROOT=$(DERIVED)/Intermediates \
	ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
	COMPILER_INDEX_STORE_ENABLE=NO \
	CODE_SIGN_IDENTITY="$(FF_SIGN_IDENTITY)" CODE_SIGNING_REQUIRED=NO \
	CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
	$(SPM_ARGS)

.DEFAULT_GOAL := build

BLUE := \033[0;34m
GREEN := \033[0;32m
YELLOW := \033[1;33m
RED := \033[0;31m
NC := \033[0m

.PHONY: build app release test rust-test swift-test integration-test \
	clean setup run demo beta version bump-version warnings help desktop-copy \
	test-fast qa-tour visual-diff

# =============================================================================
# 构建
# =============================================================================

## bump-version: 按 A.B.C-yymmddxx 规则递增内部构建号（CFBundleVersion）
bump-version:
	@bash $(SCRIPT_DIR)/bump-version.sh

## build: Debug 构建（Rust + Swift），构建号自动递增，并自动覆盖桌面副本
build: rust
	@echo "$(BLUE)Bumping build number...$(NC)"
	@echo "$(GREEN)✓ 版本 $$(bash $(SCRIPT_DIR)/bump-version.sh)$(NC)"
	@echo "$(BLUE)Building Swift (Debug)...$(NC)"
	@$(XCB) -configuration Debug build > /tmp/ff-build.log 2>&1; \
	  grep -E "error:|BUILD SUCCEEDED|BUILD FAILED" /tmp/ff-build.log | tail -5 || true; \
	  grep -q "BUILD SUCCEEDED" /tmp/ff-build.log
	@test -d "$(APP_DEBUG)" && echo "$(GREEN)✓ $(APP_DEBUG)$(NC)" || (echo "$(RED)✗ 构建失败$(NC)"; exit 1)
	@echo "$(BLUE)Deploying to Desktop copy...$(NC)"
	@bash $(SCRIPT_DIR)/deploy-desktop-copy.sh "$(APP_DEBUG)"

## desktop-copy: 只把当前 Debug 产物覆盖到桌面副本（不重新构建）
desktop-copy:
	@bash $(SCRIPT_DIR)/deploy-desktop-copy.sh "$(APP_DEBUG)"

## app: build 的别名
app: build

## release: Release 构建（可直接分发），构建号自动递增
release: 
	@echo "$(GREEN)✓ 版本 $$(bash $(SCRIPT_DIR)/bump-version.sh)$(NC)"
	@echo "$(BLUE)Building Rust (Release)...$(NC)"
	@bash $(BUILD_SCRIPT) Release >/dev/null
	@echo "$(BLUE)Building Swift (Release)...$(NC)"
	@$(XCB) -configuration Release build 2>&1 | grep -E "error:|BUILD SUCCEEDED|BUILD FAILED" || true
	@test -d "$(APP_RELEASE)" && echo "$(GREEN)✓ $(APP_RELEASE)$(NC)" || (echo "$(RED)✗ Release 构建失败$(NC)"; exit 1)

## cache-dirs: 确保外置缓存目录存在（M00）
cache-dirs:
	@mkdir -p $(DERIVED) $(SPM_SOURCE_PACKAGES) $(SPM_CACHE) $(XCTEST_BUILD_DERIVED) $(CARGO_TARGET_DIR) $(FF_DESKTOP_BACKUP_DIR)

## rust: 构建 Rust core（Debug）
rust: cache-dirs
	@echo "$(BLUE)Building Rust core...$(NC)"
	@bash $(BUILD_SCRIPT) >/dev/null && echo "$(GREEN)✓ Rust core$(NC)"

## demo: Debug 构建并复制到桌面（用户实测用）
## H01：覆盖后必须刷 LaunchServices 注册并 touch 包，否则 Dock/Finder 会沿用旧 icns 缓存，
##      表现为「Dock 图标一片空白」。这一步只影响本机图标缓存，不改构建产物。
demo: build
	@echo "$(GREEN)✓ 桌面副本已就绪：$(DESKTOP_APP)$(NC)"
	@echo "$(YELLOW)  本机签名身份：FlowFinder Local Dev（部署脚本严格校验；不再回退 ad-hoc）$(NC)"

## beta: 打测试版 DMG/ZIP 到 build-beta/，构建号自动递增
beta:
	@bash $(SCRIPT_DIR)/bump-version.sh >/dev/null
	@bash $(SCRIPT_DIR)/package-beta.sh

# =============================================================================
# 测试
# =============================================================================

## test: 全部测试（Rust + Swift）
test: rust-test swift-test
	@echo "$(GREEN)✓ All tests passed$(NC)"

## rust-test: Rust 单元测试（串行跑：FFI 层有进程级全局扫描状态，并行会互抢）
# `--test-threads=1`：ffi::tests 的 dedup/scan 用例共享同一份全局进度与 cancel 标志，
# 并行执行时会出现「timed out waiting for: scan A in progress」这类互抢假失败（实测
# 并行 12–13 条红、串行 238/238 全绿，用例与断言一字未改）。
# `set -o pipefail`：原先 `| tail -5` 会把 cargo 的非零退出码吃掉，门禁对 Rust 形同虚设。
rust-test:
	@echo "$(BLUE)Running Rust tests...$(NC)"
	@cd $(RUST_DIR) && set -o pipefail && cargo test -- --test-threads=1 2>&1 | tail -5

## static-scan: 静态规范扫描（v0.8.1 Task 6.2 门禁第 4 项；0 裸字体 / 0 裸 systemSymbolName / 0 裸色值 / 0 Lucide）
static-scan:
	@bash $(SCRIPT_DIR)/static-scan.sh

## swift-test: Swift XCTest（走 xcodebuild，不是 swift test）
#
# 4 条历史 skip（v0.8.1 定稿）：全部是**外置卷 I/O 停顿**导致的假失败，隔离单跑必过：
#   FFBatch2IntegrationTests/testHardcodedTokenBudget         读 UI/ 源码，外置卷 open() 挂死
#   FFBatchRenameTests/testBottomBarControlsArePainted        同上
#   FFChromeIconTests/testNavigationCallSitesUseResolver      String(contentsOf:) 外置卷停顿
#   DuplicateScanBrowseRegressionTests/testBrowseSheetReappearsAfterDeleteAndRescan  30s 超时
# 静态扫描已搬到 make static-scan（shell 里读文件，不进 XCTest 宿主）。
# 注意 9（2026-11-30 实测，外置盘 DerivedData）：测试宿主是 FlowFinder.app，
#   主二进制 `FlowFinder.debug.dylib` 有 119 MB。冷启动时 dyld 在读它的时候会停在
#   `__open` 上不动（sample 栈顶 1489 帧全在 dyld::SyscallDelegate::mapFileReadOnly
#   → open），xcodebuild 等 341 s 后报
#   `The test runner hung before establishing connection`。同一安装包页面缓存预热后
#   （cat 一遍全部文件）连跑 3 次 8/0 全过，隔离单跑也全过——所以这不是代码问题，
#   是外置盘首读停顿。所以必须「先建、再预读、最后只跑」三步分开：`xcodebuild test`
#   会把建与跑放在同一条命令里，刚建出来的 bundle 又是冷的，预热无效。
#   实测三步走：build-for-testing（TEST BUILD SUCCEEDED）→ cat 预读 →
#   test-without-building 1441/0 TEST EXECUTE SUCCEEDED 121 s。
SWIFT_TEST_SKIPS := \
	-skip-testing:FlowFinderTests/FFBatch2IntegrationTests/testHardcodedTokenBudget \
	-skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted \
	-skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver \
	-skip-testing:FlowFinderTests/DuplicateScanBrowseRegressionTests/testBrowseSheetReappearsAfterDeleteAndRescan

swift-test:
	@echo "$(BLUE)Running Swift XCTest...$(NC)"
	@XCTEST_DERIVED=$(XCTEST_DERIVED) \
	  XCTEST_RUN_ROOT=$(XCTEST_RUN_ROOT) \
	  SPM_SOURCE_PACKAGES=$(SPM_SOURCE_PACKAGES) \
	  SPM_CACHE=$(SPM_CACHE) \
	  TEST_HOME=$(TEST_HOME) bash $(SCRIPT_DIR)/swift-test.sh

## test-fast: 快通道回归（聚焦本轮改动的 8 个测试类，约 1 分钟；不替代全量 swift-test）
#
# Plan 08 · M5 Q03。为什么单独一条：全量 1,600+ 条要 3–8 分钟，而改一处 SwiftUI 卡片
# 时最需要的是「我这一改有没有把卡头 / 底坞 / 卡片流打红」。这里只跑与之直接相关的类。
FAST_TEST_TARGETS := \
	-only-testing:FlowFinderTests/FFCardDeckV081Tests \
	-only-testing:FlowFinderTests/FFLiquidGlassCardsSmokeTests \
	-only-testing:FlowFinderTests/FFSpecialCardsAndPluginsSmokeTests \
	-only-testing:FlowFinderTests/FFInteractionProbeTests \
	-only-testing:FlowFinderTests/FFUnifiedBottomDockTests \
	-only-testing:FlowFinderTests/FFSettingsPolishTests \
	-only-testing:FlowFinderTests/FFContextMenuScenesV081Tests \
	-only-testing:FlowFinderTests/FFPlan08DecouplingAndFixesTests

test-fast:
	@echo "$(BLUE)Running focused Swift XCTest (fast lane)...$(NC)"
	@XCTEST_DERIVED=$(XCTEST_DERIVED) \
	  XCTEST_RUN_ROOT=$(XCTEST_RUN_ROOT) \
	  SPM_SOURCE_PACKAGES=$(SPM_SOURCE_PACKAGES) \
	  SPM_CACHE=$(SPM_CACHE) \
	  TEST_HOME=$(TEST_HOME) \
	  FF_FAST_ONLY="$(FAST_TEST_TARGETS)" \
	  bash $(SCRIPT_DIR)/swift-test.sh

## qa-tour: 内建 QA 自动巡检（真机窗口 + 7 项断言 + 10 卡深/浅抓拍）
#
# Plan 08 · M5 Q01/Q03。走的是 DEBUG 桌面副本而不是测试宿主：这些断言要真实窗口、
# 真实事件循环与真实 screencapture。产物落在 .tmp/round08-evidence-<日期>/。
QA_TOUR_DIR ?= $(CURDIR)/.tmp/round08-evidence-20261205
QA_TOUR_APP ?= $(APP_DEBUG)

qa-tour:
	@echo "$(BLUE)Running built-in QA tour...$(NC)"
	@mkdir -p "$(QA_TOUR_DIR)"
	@pkill -f "MacOS/FlowFinder" 2>/dev/null || true
	@sleep 1
	@"$(QA_TOUR_APP)/Contents/MacOS/FlowFinder" --qa-tour --qa-output "$(QA_TOUR_DIR)" > /tmp/ff-qa-tour.log 2>&1 || true
	@grep -E "^\[QA-TOUR\]" /tmp/ff-qa-tour.log || true
	@test -f "$(QA_TOUR_DIR)/qa-report.json" || (echo "$(RED)✗ 未生成 qa-report.json$(NC)"; exit 1)
	@grep -q '"allPassed" : true' "$(QA_TOUR_DIR)/qa-report.json" && echo "$(GREEN)✓ [QA-TOUR] PASS$(NC)" || (echo "$(RED)✗ [QA-TOUR] FAIL$(NC)"; exit 1)

## visual-diff: 生成离线 visual-diff.html（qa-report 断言 + 深/浅并排 + difference 叠层）
visual-diff:
	@echo "$(BLUE)Building visual diff report...$(NC)"
	@/usr/bin/python3 $(SCRIPT_DIR)/qa-visual-diff.py --input "$(QA_TOUR_DIR)" --output "$(QA_TOUR_DIR)/visual-diff.html"
	@test -f "$(QA_TOUR_DIR)/visual-diff.html" && echo "$(GREEN)✓ $(QA_TOUR_DIR)/visual-diff.html$(NC)" || (echo "$(RED)✗ visual-diff.html 未生成$(NC)"; exit 1)

## integration-test: 集成测试
integration-test: rust
	@bash $(SCRIPT_DIR)/integration-test.sh

# =============================================================================
# 诊断
# =============================================================================

## version: 打印当前版本（唯一真源：Xcode 工程）
version:
	@bash -c 'source $(SCRIPT_DIR)/lib-version.sh; echo "版本: $$FF_DISPLAY_VERSION Beta（A.B.C-yymmddxx）"'

## warnings: 统计编译警告数
warnings:
	@echo "$(BLUE)统计编译警告...$(NC)"
	@$(XCB) -configuration Debug clean build 2>&1 | grep -cE "warning:" || echo 0

## run: 启动 Debug 产物
run: build
	@open "$(APP_DEBUG)"

# =============================================================================
# 维护
# =============================================================================

## clean: 清理全部构建产物
clean:
	@echo "$(BLUE)Cleaning...$(NC)"
	@cd $(RUST_DIR) && cargo clean 2>/dev/null || true
	@rm -rf build build-beta
	@rm -f $(SWIFT_DIR)/FlowFinder/Libraries/*.dylib
	@rm -f $(SWIFT_DIR)/FlowFinder/Libraries/*.a
	@rm -rf $(XCODEPROJ)/project.xcworkspace $(XCODEPROJ)/xcuserdata
	@echo "$(GREEN)✓ Clean completed$(NC)"

## setup: 首次环境配置
setup:
	@bash $(SETUP_SCRIPT)

## xcode: 用 Xcode 打开工程
xcode:
	@open $(XCODEPROJ)

## help: 显示帮助
help:
	@echo "FlowFinder Native Build System"
	@echo "=============================="
	@echo ""
	@grep -E '^## ' $(MAKEFILE_LIST) | sed 's/## /  /'
