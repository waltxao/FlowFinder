import SwiftUI
import AppKit

/// Q03（2026-12-03 用户裁定·搜索重构）：顶栏原地搜索的**轻量下拉**。
///
/// 为什么不做居中模态浮层：用户按 ⌘⇧F 时视线在顶栏，弹一个盖住整个窗口的
/// 搜索面板会把「我现在在哪个目录、旁边有哪些卡」全部抹掉。这里只垂落一张
/// 360pt 宽的玻璃卡：两组结果（已打开卡片优先 + 全盘快速匹配），点一条就跳过去，
/// 回车或点底部才升格成独立搜索卡片（那时才需要完整的结果列表与筛选器）。

/// 下拉里的一行。
struct FFTopBarSearchHit: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 当前窗口已打开的卡片（按标题命中）。
        case openCard
        /// 全盘快速匹配的文件 / 目录。
        case diskItem
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let symbolName: String
    /// 磁盘命中项的完整路径（卡片命中项为 nil）。
    let path: String?
    /// 卡片命中项对应的卡 id。
    let cardID: UUID?

    init(id: String,
         kind: Kind,
         title: String,
         subtitle: String,
         symbolName: String,
         path: String? = nil,
         cardID: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.path = path
        self.cardID = cardID
    }
}

/// 下拉的数据模型：两组结果 + 检索中标记。
@MainActor
final class FFTopBarSearchDropdownModel: ObservableObject {
    /// 全盘快速匹配最多显示几条（再多就该升格了）。
    static let maxDiskHits = 6

    @Published var query: String = ""
    @Published var cardHits: [FFTopBarSearchHit] = []
    @Published var diskHits: [FFTopBarSearchHit] = []
    @Published var isSearching = false

    /// 有没有任何可点的结果（决定底部「升格」是否高亮）。
    var hasHits: Bool { !cardHits.isEmpty || !diskHits.isEmpty }

    func reset() {
        query = ""
        cardHits = []
        diskHits = []
        isSearching = false
    }
}

/// 顶栏搜索下拉的视觉层。
struct FFTopBarSearchDropdownSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject var model: FFTopBarSearchDropdownModel
    /// Plan 10B-Fix · T2：海拔投影要按外观选色温（浅色冷蓝灰 / 深色纯黑）。
    @Environment(\.colorScheme) private var colorScheme
    var onPick: (FFTopBarSearchHit) -> Void = { _ in }
    var onPromote: () -> Void = {}
    /// P0-4（Plan 09 · M1）：把**卡片的真实内容高度**回传给控制器。
    /// 控制器据此异步设 NSPanel 高度（上限 480pt），彻底消灭 120pt 裁切。
    var onContentHeightChange: (CGFloat) -> Void = { _ in }

    /// P0-4（Plan 09 · M1）：面板几何真源 —— 卡片宽、透明阴影画布、内容高度上限。
    ///
    /// 三处 P0 的第三处（黑色硬方框）根因就在这里：旧实现卡片 `.shadow(radius: 18)`
    /// 画在**等宽 360pt 的 NSPanel** 里，panel 内容视图铺满且不透明，投影一溢出就被
    /// 窗口边界裁成四条黑边。现在卡片四周留 `shadowCanvas` 的纯透明画布，
    /// NSPanel 尺寸 = 卡片 + 两侧画布，投影有地方落，边缘不再是方的。
    static let cardWidth: CGFloat = 360
    static let shadowCanvas: CGFloat = 28
    /// P0-4 第二处（120pt 裁切）：内容高度上限，超出走内部滚动而不是被窗口切掉。
    static let maxCardHeight: CGFloat = 480

    private var labelColor: Color { Color(nsColor: .labelColor) }
    private var secondaryColor: Color { Color(nsColor: .secondaryLabelColor) }

    /// 实测 ScrollView 内部内容自然高度（避免 ScrollView 在 NSPanel 中塌缩而不随结果撑开）。
    @State private var scrollContentHeight: CGFloat = 44
    /// 底部升格区 + 分隔线 + 卡片上下内边距的固定高度。
    private static let chromeFooterHeight: CGFloat = 54

    private var resolvedScrollHeight: CGFloat {
        min(Self.maxCardHeight - Self.chromeFooterHeight, max(36, scrollContentHeight))
    }

    var body: some View {
        // P0-4（Plan 09 · M1）：三层结构 —— 透明阴影画布 → 玻璃圆角卡 → 可滚动内容。
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        hintRow
                    } else if !model.hasHits {
                        emptyRow
                    } else {
                        if !model.cardHits.isEmpty {
                            groupHeader("当前窗口已打开卡片")
                            ForEach(model.cardHits) { hit in row(hit) }
                        }
                        if !model.diskHits.isEmpty {
                            groupHeader("全盘快速匹配")
                            ForEach(model.diskHits) { hit in row(hit) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { updateMeasuredContentHeight(proxy.size.height) }
                            .onChange(of: proxy.size.height) { _, newValue in
                                updateMeasuredContentHeight(newValue)
                            }
                    }
                )
            }
            .frame(height: resolvedScrollHeight)
            .scrollIndicators(.never)
            Divider().opacity(0.5)
            promoteRow
        }
        .padding(.vertical, 8)
        .frame(width: Self.cardWidth)
        .glassEffect(FFGlassTone.regular(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
        .ffElevationShadow(.floating, isDark: colorScheme == .dark)
        // 透明画布：卡片四周各留 shadowCanvas，投影有地方落，NSPanel 边缘不再是硬方框。
        .padding(Self.shadowCanvas)
    }

    private func updateMeasuredContentHeight(_ innerHeight: CGFloat) {
        let clampedInner = max(36, ceil(innerHeight))
        if abs(scrollContentHeight - clampedInner) > 0.5 {
            scrollContentHeight = clampedInner
        }
        let totalHeight = min(Self.maxCardHeight, clampedInner + Self.chromeFooterHeight)
        onContentHeightChange(totalHeight)
    }

    private var hintRow: some View {
        Text("输入关键词，先在本窗口已打开的卡片里找，再到整台 Mac 上找。")
            .font(.system(size: 11.5))
            .foregroundStyle(secondaryColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyRow: some View {
        HStack(spacing: 8) {
            if model.isSearching {
                ProgressView().controlSize(.small)
                Text("正在搜索…")
            } else {
                // Plan 10B-Fix · T4：11.5pt 属 ≤13pt 小图标档 → .semibold。
                Image(systemName: "magnifyingglass")
                    .fontWeight(.semibold)
                Text("没有匹配项，按回车在独立搜索卡片里看全部")
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(secondaryColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(secondaryColor)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }

    private func row(_ hit: FFTopBarSearchHit) -> some View {
        SearchHitRow(hit: hit, onPick: onPick)
    }

    private var promoteRow: some View {
        PromoteRow(onPromote: onPromote)
    }
}

// MARK: - 悬停小视图（行悬停反馈）

/// W9B2-3.5：搜索下拉单条结果（带悬停浅灰高亮）。
private struct SearchHitRow: View {
    let hit: FFTopBarSearchHit
    let onPick: (FFTopBarSearchHit) -> Void
    @ObservedObject private var accentStore = FFAccentStore.shared
    @State private var isHovered = false

    private var labelColor: Color { Color(nsColor: .labelColor) }
    private var secondaryColor: Color { Color(nsColor: .secondaryLabelColor) }

    var body: some View {
        Button {
            onPick(hit)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: hit.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(hit.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(hit.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear))
            .animation(.easeOut(duration: 0.12), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// W9B2-3.5：底部升格行（悬停时同色系高亮）。
private struct PromoteRow: View {
    let onPromote: () -> Void
    @ObservedObject private var accentStore = FFAccentStore.shared
    @State private var isHovered = false

    private var secondaryColor: Color { Color(nsColor: .secondaryLabelColor) }

    var body: some View {
        Button {
            onPromote()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("在搜索卡片中打开（查看全部与筛选）")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 0)
                Text("↵")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(secondaryColor)
            }
            .foregroundStyle(Color(nsColor: FFAccent.readableForeground(from: accentStore.color, minContrast: 4.5)))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear))
            .animation(.easeOut(duration: 0.12), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier("topBar.searchPromote")
    }
}
