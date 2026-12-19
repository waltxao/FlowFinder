#!/usr/bin/env python3
"""Plan 10A · T1 新增铁笼（第 11–16 项）的唯一判据实现。

为什么单独一个 python 文件而不是写在 static-scan.sh 里：这 6 项都需要「剥离注释后再判」
与「按文件白名单判定」，bash + BSD grep 做不到（本仓刚被 BSD grep 无 -P 的假绿坑过）。

输出契约与 check-corner-curve.py 一致：命中行逐条打印到 stdout，**最后一行是计数**。
调用方读最后一行判 0/非 0，读前面几行做失败详情。
"""
import argparse
import os
import re
import sys

# 第 12 项白名单：底坞背板尚未在 10B 清零前的历史遗留。
DOCK_BACKING_ALLOWLIST = set()  # Plan 10B · T1：全仓 .dockBacking( 永久 0 容忍

# 第 13 项白名单：仍在 SwiftUI 体内同步取图标的既有文件（10D 清零）。
# 第 13 项白名单：**永久清空**（Wave 2 · W2-B2）。
#
# 旧白名单豁免了四处「同步调 `NSWorkspace.shared.icon`」的 SwiftUI 文件，
# 理由写的是「这几处图标必须即时可用」。但真机证据否掉了这个理由：
#   · 搜索结果一次几十行，滚动时逐行同步查询，主线程掉帧；
#   · 查重卡的文本预览回退、侧栏几十行卷/收藏同理；
#   · 外置卷 / 网络卷 / TCC 未授权路径上，单次 LaunchServices 查询可达数十毫秒。
# 现在全部改走 `ThumbnailManager`（内存缓存 + 后台队列）与 `FFAsyncIconView`。
# 这里留空集合是**故意**的：机制仍在，但没有任何文件可以再被豁免 ——
# 谁想加回来，必须先证明那处图标无法异步（而 `FFAsyncIconView` 已经覆盖了所有形态）。
WORKSPACE_ICON_ALLOWLIST: set[str] = set()

# 第 14 项白名单：**永久清空**（Plan 10C-R3 · D1）。
#
# 旧白名单里的两个文件（侧栏宿主 / 顶栏玻璃簇宿主）在 10C-R3 里已改成
#「常驻 NSHostingView + 持久化 ObservableObject 盒子」增量刷新，全仓
# `.rootView =` 归零。这里留一个空集合是**故意**的：白名单机制仍在，
# 但没有任何文件可以再被豁免 —— 谁想加回来，必须先解释为什么整树重灌是必要的。
ROOT_VIEW_ALLOWLIST = set()

# 第 17 项白名单：窗口级**系统**确认允许使用原生 NSAlert（Wave 7 · W7-2 方案 A）。
#
# 这些是「操作系统层面的权限 / 删除 / 退出 / 单实例」协商，用户预期就是系统统一样式。
# 只允许 `beginSheetModal(for:)` 非阻塞呈现，绝不允许 `runModal()`。
WINDOW_LEVEL_ALERT_ALLOWLIST = {
    "UI/FFPermissionGate.swift",
    "UI/FFPaneActionsController.swift",
    "UI/DeleteConfirmDialog.swift",
    "UI/MainWindowController.swift",
    "Bridge/FFInstanceGuard.swift",
}

# 第 17 项白名单：无窗口启动阶段的 `runModal()` 兜底（没有可挂 sheet 的宿主）。
NO_WINDOW_BOOTSTRAP_ALLOWLIST = {
    "UI/FFPermissionGate.swift",
}

# 第 15 项白名单：Plan 10A 开工时已超 500 行的历史文件（只许缩短，不许再长）。
OVERSIZE_ALLOWLIST = {
    "Bridge/CoreBridge.swift",
    "Bridge/FFIFunctions.swift",
    "Bridge/ThumbnailManager.swift",
    "Model/PaneState.swift",
    "Model/SmartFolder.swift",
    "Model/TagIndexStore.swift",
    "Model/TagRules.swift",
    "Model/TagSystem.swift",
    "QA/FFQATourRunner.swift",
    "UI/BatchRenameWindowController.swift",
    "UI/BreadcrumbBar.swift",
    "UI/DuplicateScanWindowController.swift",
    "UI/ExpandableDetailsBar+Layout.swift",
    "UI/ExpandableDetailsBar+Setup.swift",
    "UI/ExpandableDetailsBar.swift",
    "UI/FFCardDeckStageController.swift",
    "UI/FFCommon.swift",
    "UI/FFComponents.swift",
    "UI/FFDedupCardView.swift",
    "UI/FFListColumns.swift",
    "UI/FFPaneActionsController.swift",
    "UI/FFPaneDrag.swift",
    "UI/FFPillRail.swift",
    "UI/FFPreviewToolPage.swift",
    "UI/FFSmartFolderSheets.swift",
    "UI/FFTagManagerPage.swift",
    "UI/FFTagManagerSheets.swift",
    "UI/FFTextEditorCardView.swift",
    "UI/FFToolsBar.swift",
    "UI/FFWorkspaceCardView.swift",
    "UI/FileGridView.swift",
    "UI/FileInfoWindowController.swift",
    "UI/FileListView.swift",
    "UI/MainWindowController+DockOverlays.swift",
    "UI/MainWindowController+FileOps.swift",
    "UI/MainWindowController+MenuActions.swift",
    "UI/MainWindowController+PaneCoordination.swift",
    "UI/MainWindowController+PaneSlots.swift",
    "UI/MainWindowController+Tabs.swift",
    "UI/MainWindowController+ToolTabs.swift",
    "UI/MainWindowController+WindowChrome.swift",
    "UI/MainWindowController.swift",
    "UI/PaneTabs.swift",
    "UI/PaneToolbar.swift",
    "UI/SearchPanelController.swift",
    "UI/SettingsSectionView.swift",
    "UI/SettingsWindowController.swift",
    "UI/SidebarView.swift",
    "UI/SwiftUI/BottomDock/FFBottomDockInspectorView.swift",
    "UI/SwiftUI/FFCardOverviewSwiftUIView.swift",
    "UI/SwiftUI/FFDedupCardSwiftUIView.swift",
    "UI/SwiftUI/FFFolderSyncSwiftUIView.swift",
    "UI/SwiftUI/FFSearchCardSwiftUIView.swift",
    "UI/SwiftUI/FFSettingsCardSwiftUIView.swift",
    "UI/SwiftUI/Sidebar/FFSidebarSwiftUIView.swift",
    "UI/Window/MainWindowController+SelfTests.swift",
}

TEST_OVERSIZE_ALLOWLIST = {
    "FFBatch2IntegrationTests.swift",
    "FFCardDeckV081Tests.swift",
    "FFCardDragV081Tests.swift",
    "FFCardEditingV081Tests.swift",
    "FFFinderCoreParityV081Tests.swift",
    "FFK03VisualEvidenceTests.swift",
    "FFLiquidGlassCardsSmokeTests.swift",
    "FFPlan08DecouplingAndFixesTests.swift",
    "FFPlan09P0AndCardHeaderTests.swift",
    "FFShellLayoutTests.swift",
    "FFThirdPartyAIKeychainV081Tests.swift",
    "FFToolsBarV2Tests.swift",
    "FFTopBarV081Tests.swift",
    "FFUnifiedBottomDockTests.swift",
    "FlowFinderTests.swift",
    "FlowFinderUITreeAuditTests.swift",
    "InteractionRegressionTests.swift",
    "PaneStateDeleteFilterTests.swift",
    "SmartFolderTests.swift",
    "TagRuleTests.swift",
    "TagSystemTests.swift",
}


def swift_files(root):
    """遍历 app 源码与测试两棵树的全部 .swift，返回 (显示用相对路径, 绝对路径, 归属key)。"""
    out = []
    app_root = os.path.join(root, "FlowFinder", "FlowFinder")
    test_root = os.path.join(root, "FlowFinder", "Tests", "FlowFinderTests")
    for base, prefix in ((app_root, ""), (test_root, "TEST:")):
        for dirpath, _, names in os.walk(base):
            for name in sorted(names):
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(dirpath, name)
                rel = os.path.relpath(path, base)
                out.append((prefix + rel, path, prefix))
    return out


def code_of(line):
    """剥掉行尾注释：本仓用 `//`（含 `///`）。字符串里的 `//`（URL）会被误剥，
    但对本文件 6 项判据的 4 个匹配片段不构成影响 —— 它们都不会出现在 URL 里。"""
    return line.split("//")[0]


def scan(root, needle, allowlist=None, only_swiftui=False, only_tests=False):
    hits = []
    for rel, path, prefix in swift_files(root):
        is_test = prefix.startswith("TEST:")
        if only_tests and not is_test:
            continue
        if not only_tests and is_test:
            continue
        if only_swiftui and not rel.startswith("UI/SwiftUI/"):
            continue
        if allowlist is not None and rel in allowlist:
            continue
        try:
            lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
        except OSError:
            continue
        for number, line in enumerate(lines, 1):
            if needle in code_of(line):
                hits.append(f"{rel}:{number}: {line.strip()[:100]}")
    return hits


def gate_11(root):
    """第 11 项：ScrollView(.horizontal 全仓 0 容忍（Plan 10A · T6 已清零）。"""
    return scan(root, "ScrollView(.horizontal")


def gate_12(root):
    """第 12 项：非白名单文件禁止新增 .dockBacking(。"""
    return scan(root, ".dockBacking(", allowlist=DOCK_BACKING_ALLOWLIST)


def gate_13(root):
    """第 13 项：非白名单 SwiftUI 文件禁止同步调用 NSWorkspace.shared.icon(。"""
    return scan(root, "NSWorkspace.shared.icon(",
                allowlist=WORKSPACE_ICON_ALLOWLIST, only_swiftui=True)


def gate_14(root):
    """第 14 项：全仓禁止 `.rootView =` 整树重灌（Plan 10C-R3 · D1 起 0 容忍）。

    正则从 `hosting\.rootView\s*=` 加强为 `\.rootView\s*=`：旧口径只抓得到
    `hosting.rootView =`，而实际造成崩溃的还有 `inspectorHost?.rootView =`、
    `swiftUIHost?.rootView =`、`self.host?.rootView =` 三种变体，它们在旧判据下
    全部漏网（10 处里有 7 处是漏的）。把前缀去掉后，任何接收者写 `.rootView =`
    都会命中 —— 这才是崩溃栈 `NSHostingView.rootView.setter → setNeedsUpdateConstraints`
    的真正入口。
    """
    hits = []
    for rel, path, prefix in swift_files(root):
        if prefix.startswith("TEST:") or rel in ROOT_VIEW_ALLOWLIST:
            continue
        try:
            lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
        except OSError:
            continue
        for number, line in enumerate(lines, 1):
            code = code_of(line)
            if re.search(r"\.rootView\s*=", code):
                hits.append(f"{rel}:{number}: {line.strip()[:100]}")
    return hits


def sloc_of(path):
    """统计**有效代码行**（SLOC）：剥离 `//`、`///` 行注释、`/* … */` 块注释与纯空行。

    为什么改成 SLOC 而不是物理行数（Plan 10B 起生效）：
    物理行数会把注释与可读换行一起算进预算，结果是「为了过门禁而删掉解释性注释、
    把多行 SwiftUI 链压成一行」——那恰好让代码更难读、更容易改出视觉漂移。
    SLOC 只约束真正的代码量，注释与排版可以按可读性自由写。

    块注释按状态机跨行处理（`/*` 开、`*/` 关），字符串里的 `//`（URL）会被误剥，
    但本仓判据不依赖 URL 内容，与 `code_of()` 保持同一取舍。
    """
    count = 0
    in_block = False
    try:
        handle = open(path, encoding="utf-8", errors="replace")
    except OSError:
        return 0
    with handle as f:
        for raw in f:
            line = raw
            if in_block:
                end = line.find("*/")
                if end < 0:
                    continue
                line = line[end + 2:]
                in_block = False
            # 处理本行内可能出现的块注释（支持同一行多段）
            while True:
                start = line.find("/*")
                if start < 0:
                    break
                end = line.find("*/", start + 2)
                if end < 0:
                    line = line[:start]
                    in_block = True
                    break
                line = line[:start] + line[end + 2:]
            # 剥行尾注释后判断是否还有代码
            code = line.split("//")[0].strip()
            if code:
                count += 1
    return count


def gate_15(root):
    """第 15 项：新建 Swift 源码文件 ≤ 600 有效代码行（SLOC）。

    Plan 10B 起口径变更：500 物理行 → 600 SLOC。白名单里的存量文件仍只许缩短。
    """
    hits = []
    for rel, path, prefix in swift_files(root):
        key = rel[len("TEST:"):] if prefix.startswith("TEST:") else rel
        allow = TEST_OVERSIZE_ALLOWLIST if prefix.startswith("TEST:") else OVERSIZE_ALLOWLIST
        if key in allow:
            continue
        count = sloc_of(path)
        if count > 600:
            hits.append(f"{rel}: {count} 有效代码行（上限 600 SLOC）")
    return hits


def gate_16(root):
    """第 16 项：测试文件禁止裸写未隔离的 TagCatalog.shared。

    判据：测试文件里出现 `TagCatalog.shared`，但整份文件从未出现 `storeOverride`
    —— 那就是直接读写用户真实标签库（本仓已被这条路径污染过：用户侧栏里长出了
    「回归红 / 后台绿 / 会话A」等测试垃圾标签）。
    """
    hits = []
    for rel, path, prefix in swift_files(root):
        if not prefix.startswith("TEST:"):
            continue
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        # W4B-0.15：必须在**剥注释后**判定 `storeOverride` ——
        # 旧实现查原始文本，于是在注释里写一句 `storeOverride` 就能整份文件绕过门禁。
        code_lines = [code_of(l) for l in text.splitlines()]
        code_text = chr(10).join(code_lines)
        if "TagCatalog.shared" not in code_text or "storeOverride" in code_text:
            continue
        for number, line in enumerate(code_lines, 1):
            if "TagCatalog.shared" in line:
                hits.append(f"{rel}:{number}: {line.strip()[:100]}")
    return hits


def gate_17(root):
    """第 17 项：**同步阻塞**弹窗禁令 + 窗口级系统确认白名单（Wave 7 · W7-2 方案 A）。

    判据分两条：
      ① `runModal()`（含 `alert.runModal()`）在主线程另起 run loop、阻塞事件分发，
         全仓**禁止**（唯一例外：无窗口启动阶段的兜底，走 `NO_WINDOW_BOOTSTRAP_ALLOWLIST`）；
      ② `NSAlert(` 本身**允许**，但只允许出现在窗口级系统确认白名单文件里
         （文件权限引导 / 删除确认 / 退出确认 / 单实例警告），且必须用
         `beginSheetModal(for:)` 非阻塞呈现。

    为什么不干脆继续全禁：这类提示属于「操作系统层面的权限/删除协商」，
    用户预期是系统统一样式；自绘玻璃壳会让「系统权限」与「应用内询问」混为一谈。

    注意：本仓的 `code_of()` 只剥 `//` 行注释、不剥块注释，因此注释里也不要写这些字面量。
    """
    hits = []
    for rel, path, prefix in swift_files(root):
        if prefix.startswith("TEST:"):
            continue
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            code = code_of(line)
            # ① **NSAlert 的同步弹窗**全仓禁止（白名单外）——这是阻塞主线程的那一类。
            # `NSSavePanel` / `NSOpenPanel` / `FFGlassSheetHost` 的 runModal 是既有模态面板，
            # 不属于本门禁范围（它们本来就是阻塞式模态，且有各自的收口路径）。
            if ("alert.runModal()" in code or "NSAlert().runModal()" in code) \
                    and rel not in NO_WINDOW_BOOTSTRAP_ALLOWLIST:
                hits.append(f"{rel}:{number}: [alert.runModal] {line.strip()[:100]}")
            # ② NSAlert 只允许在窗口级白名单文件里出现。
            if "NSAlert(" in code and rel not in WINDOW_LEVEL_ALERT_ALLOWLIST:
                hits.append(f"{rel}:{number}: [NSAlert 非白名单] {line.strip()[:100]}")
    return hits


def gate_18(root):
    """第 18 项：生产代码禁止出现 `FFModalSheet` / `FFChoiceSheet`（Wave 4B · W4B-1.3）。

    判据：`FlowFinder/FlowFinder/` 下所有非测试 `.swift` 的非注释代码里，
    两个旧壳名字的允许数都是 **0**（且对应文件已物理删除）。

    为什么锁死到 0：Plan 10D 的铁律是「先拆旧壳再收编」——
    完成迁移的旧 `FFModalSheet` / `FFChoiceSheet` 不允许与新玻璃底座双套并存。
    留着它们，下一个改动很容易又抄起旧壳，弹窗体系就再次分裂成两套观感
    （旧壳是实心圆角 + 手搓背景，新底座是原生液态玻璃，两者叠在一屏上非常刺眼）。
    """
    hits = []
    # 精确到「类/结构体本体」，不做子串匹配：
    # `FFChoiceSheetAction` 是一个**合法保留**的动作描述类型（旧壳删了，但它被
    # 新的 `FFGlassChoiceSheet` 与全部调用点共用）。用子串匹配会把它误判成违规，
    # 于是要么门禁永远红、要么被迫给合法类型改名 —— 两种都是错的。
    banned_patterns = (
        r"\bclass\s+FFModalSheet\b",
        r"\bclass\s+FFChoiceSheet\b",
        r"\bFFModalSheet\s*\(",     # 直接实例化旧壳
        r"\bFFChoiceSheet\s*\(",
        r":\s*FFModalSheet\b",        # 继承旧壳
        r":\s*FFChoiceSheet\b",
        # Wave 4C：换皮旧壳一并封杀（只是把旧 NSWindow 改了个名，材质与按钮契约全不达标）
        r"\bclass\s+FFGlassSheetPanel\b",
        r"\bclass\s+FFGlassChoiceSheet\b",
        r"\bFFGlassSheetPanel\s*\(",
        r"\bFFGlassChoiceSheet\s*\(",
        r":\s*FFGlassSheetPanel\b",
        r":\s*FFGlassChoiceSheet\b",
        # Wave 4C：带系统箭角的原生 popover 一并封杀（Plan 10D L3 要求无箭角）
        r"\bNSPopover\s*\(",
        r"\.popover\s*\(",
    )
    for rel, path, prefix in swift_files(root):
        if prefix.startswith("TEST:"):
            continue
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        if "FFModalSheet" not in text and "FFChoiceSheet" not in text:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            code = code_of(line)
            for pattern in banned_patterns:
                if re.search(pattern, code):
                    hits.append(f"{rel}:{number}: {line.strip()[:100]}")
                    break
    return hits


GATES = {"11": gate_11, "12": gate_12, "13": gate_13, "14": gate_14,
         "15": gate_15, "16": gate_16, "17": gate_17, "18": gate_18}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", help="仓库根目录")
    parser.add_argument("--gate", required=True, choices=sorted(GATES))
    args = parser.parse_args()
    hits = GATES[args.gate](args.root)
    for hit in hits[:40]:
        print(hit)
    print(len(hits))
    return 0


if __name__ == "__main__":
    sys.exit(main())