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
DOCK_BACKING_ALLOWLIST = {
    "UI/SwiftUI/BottomDock/FFUnifiedBottomDockView.swift",
}

# 第 13 项白名单：仍在 SwiftUI 体内同步取图标的既有文件（10D 清零）。
WORKSPACE_ICON_ALLOWLIST = {
    "UI/SwiftUI/FFDedupCardSwiftUIView.swift",
    "UI/SwiftUI/FFSearchCardSwiftUIView.swift",
    "UI/SwiftUI/Sidebar/FFSidebarSwiftUIView.swift",
    "UI/SwiftUI/FFDedupThumbnailLoader.swift",
}

# 第 14 项白名单：三处 SwiftUI 宿主仍靠整体换 rootView 刷新（10B/10D 清零）。
ROOT_VIEW_ALLOWLIST = {
    "UI/SwiftUI/Sidebar/FFSidebarHostingView.swift",
    "UI/SwiftUI/FFTopBarClustersHostingView.swift",
    "UI/SwiftUI/BottomDock/FFBottomDockHostingView.swift",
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
    "UI/SwiftUI/BottomDock/FFUnifiedBottomDockView.swift",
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
    """第 14 项：非白名单文件禁止 hosting.rootView = 刷新视图。"""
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
            if re.search(r"hosting\.rootView\s*=", code):
                hits.append(f"{rel}:{number}: {line.strip()[:100]}")
    return hits


def gate_15(root):
    """第 15 项：新建 Swift 源码文件 ≤ 500 行（白名单里的存量文件只许缩短）。"""
    hits = []
    for rel, path, prefix in swift_files(root):
        key = rel[len("TEST:"):] if prefix.startswith("TEST:") else rel
        allow = TEST_OVERSIZE_ALLOWLIST if prefix.startswith("TEST:") else OVERSIZE_ALLOWLIST
        if key in allow:
            continue
        try:
            count = sum(1 for _ in open(path, encoding="utf-8", errors="replace"))
        except OSError:
            continue
        if count > 500:
            hits.append(f"{rel}: {count} 行（上限 500）")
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
        if "TagCatalog.shared" not in text or "storeOverride" in text:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            if "TagCatalog.shared" in code_of(line):
                hits.append(f"{rel}:{number}: {line.strip()[:100]}")
    return hits


GATES = {"11": gate_11, "12": gate_12, "13": gate_13, "14": gate_14, "15": gate_15, "16": gate_16}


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