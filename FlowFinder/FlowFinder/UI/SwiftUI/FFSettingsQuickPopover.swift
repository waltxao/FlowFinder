import SwiftUI
import AppKit
import Defaults

/// 顶栏 ⚙️ 的快捷面板。
///
/// N06（2026-12-02）初版把「浅色/深色/自动 + 隐藏文件 + 玻璃档位」写死成三行；
/// P02-4（2026-12-03）改成**按用户在完整设置里勾选的清单动态渲染**：
/// 固定清单一定会有人嫌「想改的那个不在里面」，用户自己勾选才是唯一不会错的默认。
///
/// 面板宽度 252pt：比初版 228pt 宽 24pt，刚好容下「文件夹优先排序」这类
/// 7 个汉字的标签 + 开关，不再折行。
struct FFSettingsQuickPopover: View {
    /// 面板宽度（252pt：最长标签 + 开关 + 内边距仍单行）。
    static let width: CGFloat = 252

    /// 「打开完整设置…」出口。由宿主注入，点击后关面板再走 ⌘, 同一条链。
    var onOpenFullSettings: () -> Void = {}
    /// 单栏专注模式的出口：由宿主注入到真实 `togglePaneMode()`。
    /// 不能在面板里自己写 `Defaults[.singlePaneMode]` —— 那个开关还要收合面板、
    /// 合并标签、走 0.36s 过渡，只改一个布尔值会让窗口与设置项长期不一致。
    var onTogglePaneMode: () -> Void = {}

    @Default(.quickPopoverItems) private var enabledItems
    @Default(.showHiddenFiles) private var showHiddenFiles
    @Default(.showFileExtensions) private var showFileExtensions
    @Default(.folderFirstSort) private var folderFirstSort
    @Default(.showFileTags) private var showFileTags
    @Default(.showSystemFiles) private var showSystemFiles
    @Default(.listDensity) private var listDensity
    @Default(.gridIconSize) private var gridIconSize
    @Default(.uiSizeLevel) private var uiSizeLevel
    @Default(.singlePaneMode) private var singlePaneMode
    @State private var appearanceMode: AppearanceMode

    init(onOpenFullSettings: @escaping () -> Void = {},
         onTogglePaneMode: @escaping () -> Void = {}) {
        self.onOpenFullSettings = onOpenFullSettings
        self.onTogglePaneMode = onTogglePaneMode
        _appearanceMode = State(initialValue: ThemeManager.shared.currentMode)
    }

    /// 勾选项 → 按 `allCases` 顺序过滤（勾选顺序不代表展示顺序，位置固定才好盲操）。
    private var visibleItems: [FFQuickPopoverItem] {
        let enabled = Set(enabledItems)
        return FFQuickPopoverItem.allCases.filter { enabled.contains($0.rawValue) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if visibleItems.isEmpty {
                // 全取消勾选时不留一块空白面板：告诉用户去哪儿把开关加回来。
                VStack(alignment: .leading, spacing: 4) {
                    Text("快捷项已全部关闭")
                        .font(.system(size: 12, weight: .medium))
                    Text("可在完整设置 › 通用 › 顶栏快捷设置菜单 中自定义。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            } else {
                ForEach(Array(visibleItems.enumerated()), id: \.element.rawValue) { index, item in
                    if index > 0 { Divider() }
                    row(for: item)
                }
            }

            Divider()

            Button {
                onOpenFullSettings()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                    Text("打开完整设置…")
                    Spacer(minLength: 4)
                    Text("⌘,")
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开完整设置卡片 (⌘,)")
            .accessibilityLabel("打开完整设置")
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(width: Self.width)
    }

    @ViewBuilder
    private func row(for item: FFQuickPopoverItem) -> some View {
        switch item {
        case .appearance:
            // 分段：浅色 / 深色 / 自动 —— 与设置卡「主题」分区读写同一份 appearance_mode。
            Picker("外观", selection: $appearanceMode) {
                ForEach(AppearanceMode.allCases, id: \.rawValue) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: appearanceMode) { _, newValue in
                ThemeManager.shared.applyMode(newValue)
            }
            .help("浅色 / 深色 / 跟随系统")
            .accessibilityLabel("外观模式")
            // 设置卡里改外观时，若这个 Popover 正开着，分段也要跟着走。
            // 两边都只订阅 ThemeManager 广播，不互相引用——否则打开顺序会决定谁是真源。
            .onReceive(NotificationCenter.default.publisher(for: .appearanceChanged)) { note in
                let mode = (note.userInfo?["mode"] as? AppearanceMode)
                    ?? ThemeManager.shared.currentMode
                if appearanceMode != mode { appearanceMode = mode }
            }

        case .paneMode:
            Toggle("单栏专注模式", isOn: paneModeBinding)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("把窗口收成单栏（⌘⇧\\ 或顶栏分栏钮同一条链）")
                .accessibilityLabel("单栏专注模式")

        case .showHiddenFiles:
            Toggle("显示隐藏文件", isOn: $showHiddenFiles)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("在列表中显示以点开头的隐藏文件 (⌘⇧.)")
                .accessibilityLabel("显示隐藏文件")

        case .showFileExtensions:
            Toggle("显示文件后缀", isOn: $showFileExtensions)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("文件名后面显示 .txt / .png 这类后缀")
                .accessibilityLabel("显示文件后缀")

        case .folderFirstSort:
            Toggle("文件夹优先排序", isOn: $folderFirstSort)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("文件夹排在文件前面，与访达一致")
                .accessibilityLabel("文件夹优先排序")

        case .showFileTags:
            Toggle("显示文件标签", isOn: $showFileTags)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("在列表与网格中显示标签色点")
                .accessibilityLabel("显示文件标签")

        case .showSystemFiles:
            Toggle("显示系统文件", isOn: $showSystemFiles)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("显示 .DS_Store、.localized 等系统文件")
                .accessibilityLabel("显示系统文件")

        case .listDensity:
            VStack(alignment: .leading, spacing: 4) {
                Text("列表行距")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("列表行距", selection: $listDensity) {
                    Text("紧凑").tag("compact")
                    Text("标准").tag("standard")
                    Text("宽松").tag("relaxed")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("列表行距")
            }

        case .gridIconSize:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("网格图标")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("\(Int(gridIconSize))pt")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $gridIconSize, in: 48...160, step: 8)
                    .controlSize(.small)
                    .accessibilityLabel("网格图标大小")
            }

        case .uiSizeLevel:
            VStack(alignment: .leading, spacing: 4) {
                Text("界面字号")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("界面字号", selection: sizeLevelBinding) {
                    ForEach(FFSizeLevel.allCases, id: \.rawValue) { level in
                        Text(level.title).tag(level.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("界面字号")
            }
        }
    }

    /// 单栏开关：读取真实状态，写入走宿主注入的 `togglePaneMode()`。
    private var paneModeBinding: Binding<Bool> {
        Binding(
            get: { singlePaneMode },
            set: { newValue in
                guard newValue != singlePaneMode else { return }
                onTogglePaneMode()
            }
        )
    }

    /// 界面字号：读写都经 `FFSizePreference`，写入时带 `.ffSizePreferenceChanged` 通知。
    private var sizeLevelBinding: Binding<String> {
        Binding(
            get: { uiSizeLevel },
            set: { raw in
                guard let level = FFSizeLevel(rawValue: raw) else { return }
                FFSizePreference.current = level
                uiSizeLevel = raw
            }
        )
    }
}
