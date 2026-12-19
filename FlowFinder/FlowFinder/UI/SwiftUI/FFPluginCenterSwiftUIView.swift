import SwiftUI
import AppKit

/// Q04（2026-12-03 用户裁定·插件架构落地）：插件中心重塑。
///
/// 三处硬要求：
/// 1. 官方内置与第三方扩展分成两段，不再混在一张列表里；
/// 2. 顶部只留「全部 / 官方内置 / 第三方扩展」分段筛选、一个筛选框和两个动作按钮，
///    原来的统计卡（可用数 / 被拒数 / 槽位数）与「Plugin SDK」字样全部撤掉 ——
///    用户要看的是「这个功能能不能关掉」，不是开发期口径；
/// 3. 内置插件的开关是零重启即时生效的：切换后立刻广播，卡头 / 侧栏 / 起始页同时显隐。
struct FFPluginCenterSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 顶部三档筛选。
    private enum Segment: String, CaseIterable, Identifiable {
        case all, builtin, thirdParty
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .builtin: return "官方内置"
            case .thirdParty: return "第三方扩展"
            }
        }
    }

    @State private var report: FFPluginScanReport
    @State private var rootPath: String
    @State private var segment: Segment = .all
    @State private var keyword = ""
    @State private var expandedPluginID: String?
    @State private var scanning = false
    @ObservedObject private var registry = FFPluginRegistry.shared

    init() {
        let manager = FFPluginHostManager.shared
        _report = State(initialValue: manager.report)
        _rootPath = State(initialValue: manager.root.path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if showsBuiltin { builtinSection }
                    if showsThirdParty { thirdPartySection }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                // Plan 09.4 · P1-1：滚底呼吸留白。旧实现最后一行（第三方扩展的
                // 「打开扩展目录」按钮 / 内置插件的开关行）紧贴卡片底边，滚到底时
                // 按钮下半截被 14pt 圆角裁掉，读作「腰斩」。
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            rescan()
            FFPluginRegistry.shared.installEnabledBuiltins()
        }
    }

    // MARK: - 顶部工具条

    /// R07（2026-12-03，Plan 05）· 方案 6A 顶部工具条。
    ///
    /// 旧实现是 `Picker(.segmented)` + 两个 `.controlSize(.small)` 灰按钮，卡宽不足时
    /// 右侧「重新扫描 / 打开插件目录」被挤成 `...` `...`（截图 05/07 的实证）。
    /// 改：分段控件走 `FFCardGlassSegmentedControl`，右侧两枚改**紧凑短文案**玻璃胶囊
    /// 并加 `.fixedSize()` —— 定了固有宽度，SwiftUI 不会再去截断。
    private var toolbar: some View {
        // B08（Plan 08 · M4）：三卡窄宽（320–440pt）下，分段胶囊 + 筛选框 + 两枚动作钮
        // 挤在一行会把分段标题压成 `…`。这里按可用宽度切两行：
        // 第一行分段胶囊 + 扫描/目录，第二行满宽筛选框。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                FFCardGlassSegmentedControl(items: Segment.allCases,
                                            title: { $0.title },
                                            selection: $segment)
                filterField
                Spacer(minLength: 8)
                actionCluster
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    FFCardGlassSegmentedControl(items: Segment.allCases,
                                                title: { $0.title },
                                                selection: $segment)
                    Spacer(minLength: 8)
                    actionCluster
                }
                filterField
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// B09（Plan 08 · M4）：扫描 / 目录收进同一枚连体玻璃胶囊，跟卡头那颗同源。
    private var actionCluster: some View {
        HStack(spacing: 6) {
            glassActionButton("扫描", tooltip: "重新扫描插件目录", identifier: "pluginCenter.action.rescan") {
                rescan()
            }
            glassActionButton("目录", tooltip: "在访达中打开插件目录", identifier: "pluginCenter.action.reveal") {
                revealFolder()
            }
        }
        .fixedSize()
    }

    /// 紧凑文案玻璃胶囊：`.fixedSize()` 钉住固有宽度，绝不再被挤成 `...`。
    private func glassActionButton(_ title: String,
                                   tooltip: String,
                                   identifier: String,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 24)
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .help(tooltip)
        .accessibilityIdentifier(identifier)
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("筛选插件…", text: $keyword)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(width: 140)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: - 官方内置

    private var showsBuiltin: Bool { segment != .thirdParty }
    private var showsThirdParty: Bool { segment != .builtin }

    private var filteredBuiltins: [FFManagedPluginItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return registry.builtinItems }
        return registry.builtinItems.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.summary.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// P03：第三方扩展的搜索过滤。与内置同一个关键词（去首尾空白、忽略大小写），
    /// 匹配清单名称 / id / 运行时显示名；被拒目录按目录名与拒绝原因匹配。
    private var filteredThirdPartyPlugins: [FFValidatedPlugin] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return report.plugins }
        return report.plugins.filter { plugin in
            plugin.manifest.name.localizedCaseInsensitiveContains(trimmed)
                || plugin.manifest.id.localizedCaseInsensitiveContains(trimmed)
                || plugin.manifest.runtime.displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var filteredThirdPartyRejections: [FFPluginRejection] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return report.rejections }
        return report.rejections.filter { rejection in
            rejection.directoryName.localizedCaseInsensitiveContains(trimmed)
                || rejection.reason.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var hasThirdPartyKeyword: Bool {
        !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var builtinSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("官方内置",
                          detail: "随应用一起提供，可随时关掉；关掉后对应入口立刻消失，数据不受影响。")
            if filteredBuiltins.isEmpty {
                Text("没有匹配的内置插件。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 8) {
                    ForEach(filteredBuiltins) { item in
                        builtinRow(item)
                    }
                }
            }
        }
    }

    /// R07（2026-12-03，Plan 05）· 方案 6A 单条插件行。
    ///
    /// 容器统一走 `FFCardGlassSubcard(isMuted: !item.isEnabled)`：停用的插件整块柔暗，
    /// 一眼能看出「这个能力现在不在位」，而不是只靠右侧开关的位置去猜。
    /// 图标徽标 32×32pt，并补「已停用」橙色微标与挂载位微胶囊。
    private func disabledEffect(_ id: String) -> String {
        switch id {
        case FFBuiltinPlugins.terminalID: return "隐藏卡头终端入口。请先在已有终端中结束需要停止的命令。"
        case FFBuiltinPlugins.dropStackID: return "隐藏侧栏暂存篮，不会移动或删除原文件。"
        case FFBuiltinPlugins.dedupID: return "隐藏查重入口和重复项筛选。关闭开关不等于取消已开始的扫描。"
        case FFBuiltinPlugins.folderSyncID: return "隐藏同步入口。已开始的同步不会因停用而回滚。"
        case FFBuiltinPlugins.tagRulesID: return "取消排队中的自动打标，当前文件完成后停止。保留规则、运行记录与手动标签。"
        default: return "停用对应入口。"
        }
    }

    private func builtinRow(_ item: FFManagedPluginItem) -> some View {
        let isExpanded = expandedPluginID == item.id
        return FFCardGlassSubcard(isMuted: !item.isEnabled) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    pluginGlyph(symbol: item.iconSymbol, token: item.tintToken)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("官方内置")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                            if !item.isEnabled {
                                Text("已停用")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1.0, 0.58, 0.0, alpha: 1)))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color(nsColor: FFDesign.Color.srgb(1.0, 0.58, 0.0, alpha: 1))
                                                  .opacity(0.14))
                                    )
                            }
                        }
                        Text(item.id == FFBuiltinPlugins.tagRulesID && !item.isEnabled
                             ? "已停止自动打标。正在写入的单个文件会处理完，已写入的标签可从运行记录撤销。手动打标仍可用。"
                             : item.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            // R07：挂载位改成微胶囊标签（旧实现是一行 10.5pt 灰字，读作正文）。
                            Text(item.mountHint)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                        }
                    }
                    Spacer(minLength: 8)
                    // L01（Plan 09 · M2）· 开关灰态根治：不再用系统 `.switch`。
                    //
                    // 原因不是「忘了 tint」，而是 `.tint` 在**玻璃卡面**上对系统 switch 的
                    // 影响被材质压掉一档：开态读作浅灰粉、与关态几乎同亮度（Plan 08 加了 tint
                    // 仍偏灰，真机复核坐实）。这里换成自绘强调色胶囊开关 —— 开态是实心强调色
                    // 白点、关态是次级灰底白点，两态亮度差 ≥ 3:1，浅色玻璃上也能一眼分辨。
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            expandedPluginID = isExpanded ? nil : item.id
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name + "停用说明")
                    .accessibilityValue(isExpanded ? "已展开" : "已收起")
                    FFAccentCapsuleSwitch(isOn: item.isEnabled) {
                        registry.setEnabled($0, for: item.id)
                    }
                    .accessibilityIdentifier("pluginCenter.toggle.\(item.id)")
                    .accessibilityLabel(item.name)
                    .accessibilityValue(item.isEnabled ? "开启" : "关闭")
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("关闭后：" + disabledEffect(item.id))
                        Text("停用不会删除已有配置，重新启用后恢复入口。")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                    .transition(.opacity)
                }
            }
        }
        .accessibilityIdentifier("pluginCenter.builtin." + item.id)
    }

    // MARK: - 第三方扩展

    private var thirdPartySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("第三方扩展",
                          detail: "仅检查清单与入口文件，不代表扩展已加载或能运行。")
            if scanning {
                ProgressView("正在扫描插件目录…")
            } else if let error = report.scanError {
                Text(error).foregroundStyle(.primary)
                Text(rootPath).font(.caption).textSelection(.enabled)
                Button("重试扫描", action: rescan)
            } else if hasThirdPartyKeyword && filteredThirdPartyPlugins.isEmpty && filteredThirdPartyRejections.isEmpty {
                // P03：搜索词非空且两列都无命中，不得回落到「还没有安装」空态误导用户。
                Text("没有匹配的第三方扩展。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("pluginCenter.thirdParty.noMatch")
            } else if report.isEmpty {
                emptyState
            } else {
                VStack(spacing: 8) {
                    ForEach(filteredThirdPartyPlugins) { plugin in
                        thirdPartyRow(title: plugin.manifest.name,
                                      detail: "\(plugin.manifest.id) · v\(plugin.manifest.version)",
                                      note: report.entryWarnings[plugin.id] ?? (plugin.manifest.runtime.displayName + " · 清单通过，入口存在，未执行"),
                                      isRejected: report.entryWarnings[plugin.id] != nil)
                    }
                    ForEach(filteredThirdPartyRejections) { rejection in
                        thirdPartyRow(title: rejection.directoryName,
                                      detail: "未通过校验",
                                      note: rejection.reason,
                                      isRejected: true)
                    }
                }
            }
        }
    }

    /// R07（2026-12-03，Plan 05）· 第三方扩展空态统一包进 `FFCardGlassSubcard`，
    /// 并给一枚「打开扩展目录」玻璃主胶囊（旧实现只有一行灰字路径，用户不知道下一步做什么）。
    private var emptyState: some View {
        FFCardGlassSubcard {
            VStack(spacing: 10) {
                // Plan 10C-R3 · A4：插件中心统一叠层图标。
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("还没有安装第三方扩展")
                    .font(.system(size: 12.5, weight: .medium))
                Text(rootPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button {
                    revealFolder()
                } label: {
                    Text("打开扩展目录")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                .help("在访达中打开第三方扩展目录")
                .accessibilityIdentifier("pluginCenter.empty.reveal")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    private func thirdPartyRow(title: String, detail: String, note: String, isRejected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(isRejected ? Color.orange : Color(nsColor: accentStore.color))
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isRejected ? Color.orange.opacity(0.5) : Color.primary.opacity(0.08),
                              lineWidth: 0.5)
        )
    }

    // MARK: - 零件

    private func sectionHeader(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 彩色圆角图标：内置插件靠颜色 + 符号区分，不用 Emoji。
    private func pluginGlyph(symbol: String, token: String) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(tint(for: token).opacity(0.18))
            .frame(width: 30, height: 30)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint(for: token))
            )
    }

    /// 插件语义色。`default` 分支回到**响应式**强调色 —— 静态方法读不到
    /// `accentStore`，所以这里改由调用方显式传入（见 `tint(for:accent:)`）。
    func tint(for token: String) -> Color {
        Self.tint(for: token, accent: accentStore.color)
    }

    /// 纯函数版（无响应式依赖），供不需要重算的场景与单测使用。
    static func tint(for token: String, accent: NSColor) -> Color {
        switch token {
        case "teal": return Color(red: 0.16, green: 0.60, blue: 0.60)
        case "indigo": return Color(red: 0.35, green: 0.38, blue: 0.85)
        case "orange": return Color(red: 0.90, green: 0.52, blue: 0.16)
        case "blue": return Color(red: 0.20, green: 0.50, blue: 0.92)
        case "purple": return Color(red: 0.62, green: 0.35, blue: 0.86)
        default: return Color(nsColor: accent)
        }
    }

    // MARK: - 动作

    private func rescan() {
        guard !scanning else { return }
        scanning = true
        let root = FFPluginHostManager.shared.root
        Task.detached(priority: .userInitiated) {
            let scanned = FFPluginHostManager(root: root).scan()
            await MainActor.run {
                scanning = false
                guard root == FFPluginHostManager.shared.root else { rescan(); return }
                FFPluginHostManager.shared.installScan(scanned)
                report = scanned
                rootPath = root.path
            }
        }
    }

    private func revealFolder() {
        let url = FFPluginHostManager.shared.root
        if !FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            catch { report.scanError = error.localizedDescription; return }
        }
        if NSWorkspace.shared.open(url) { rescan() }
        else { report.scanError = "无法打开插件目录，请检查权限" }
    }
}

extension FFPluginScanReport {
    /// 空态判定（模型里已有 isEmpty，这里只是给 SwiftUI 提供稳定的可访问名）。
    var isEmptyForDisplay: Bool { isEmpty }
}

extension FFValidatedPlugin: Identifiable {
    public var id: String { manifest.id }
}

extension FFPluginRejection: Identifiable {
    public var id: String { directoryName }
}

// MARK: - L01（Plan 09 · M2）· 强调色胶囊开关

/// 自绘的胶囊开关：开态 = 实心强调色 + 白点，关态 = 次级灰底 + 白点。
///
/// 为什么不用系统 `.toggleStyle(.switch)`：它的开态颜色取自系统控件色，
/// 在 Liquid Glass 卡面（半透磨砂 + 顶部高光）上会被材质压掉一档，
/// 开态读作浅灰粉、与关态亮度几乎相同 —— 用户看不出这个插件到底开没开。
/// 手绘一层实心胶囊后，开/关两态的亮度差 ≥ 3:1，浅色玻璃上也一眼可辨。
struct FFAccentCapsuleSwitch: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let isOn: Bool
    var onChange: (Bool) -> Void

    /// 胶囊尺寸（与系统 small switch 视觉重量对齐，不改变行高）。
    static let width: CGFloat = 32
    static let height: CGFloat = 18
    private static let knob: CGFloat = 14

    var body: some View {
        Button {
            onChange(!isOn)
        } label: {
            Capsule(style: .continuous)
                .fill(isOn ? Color(nsColor: accentStore.color)
                            : Color.primary.opacity(0.16))
                .frame(width: Self.width, height: Self.height)
                .overlay(
                    Circle()
                        .fill(Color.white)
                        .frame(width: Self.knob, height: Self.knob)
                        .shadow(color: Color.black.opacity(0.18), radius: 1.5, y: 0.5)
                        .offset(x: isOn ? (Self.width - Self.knob) / 2 - 2
                                       : -((Self.width - Self.knob) / 2 - 2))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(isOn ? 0 : 0.10), lineWidth: 0.5)
                )
                .contentShape(Capsule(style: .continuous))
                .animation(.easeOut(duration: 0.16), value: isOn)
        }
        .buttonStyle(.plain)
    }
}
