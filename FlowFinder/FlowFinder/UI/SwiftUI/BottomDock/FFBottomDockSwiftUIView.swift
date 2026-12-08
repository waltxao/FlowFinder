import SwiftUI
import AppKit

/// D07/D08（2026-11-27）· 底坞内容层：五态视觉 + 自适应圆钮收纳。
///
/// 分工（绞杀者薄壳）：
/// - **本文件**：内容排布、五态外观、动作圆钮与溢出菜单的**视觉**；
/// - **外壳（`ExpandableDetailsBar`）**：玻璃材质、几何/高度动画、点击穿透、内联改名与展开卡；
/// - 宿主的 `hitTest` 恒 nil，鼠标事件仍落到外壳拦截层，因此这里所有按钮
///   只用于**绘制**，动作由外壳按槽位命中转发（见 `actionAt(point:)`）。
struct FFBottomDockSwiftUIView: View {
    @ObservedObject var model: FFBottomDockViewModel

    /// 与既有 AppKit 收起态完全一致的内边距，换皮不改几何。
    static let leadingInset: CGFloat = 20
    static let iconSlot: CGFloat = 32
    static let iconTrailingGap: CGFloat = 10
    static let copySlot: CGFloat = 24
    static let copyTrailingInset: CGFloat = 12
    /// 态 3 的缩略图边长（计划：28×28）。
    static let thumbSize: CGFloat = 28
    /// 态 3 主药丸最小宽度（与 SlotMath 同源，避免两处漂移）。
    static var minPillWidth: CGFloat { FFBottomDockSlotMetrics.minPillWidth }
    static var buttonSize: CGFloat { FFBottomDockSlotMetrics.buttonSize }
    static var buttonGap: CGFloat { FFBottomDockSlotMetrics.buttonGap }

    private var accent: Color { Color(nsColor: model.accent) }

    var body: some View {
        Group {
            switch model.state {
            case .unfocused: unfocusedPill
            case .focusedIdle: focusedIdleCapsule
            case .focusedSelected: focusedSelectedBar
            case .expanded: focusedSelectedBar
            case .aiCommand: aiCommandBar
            // Q03：原地过滤态只在统一底坞（FFUnifiedBottomDockView）里实现；
            // 这层旧壳已退居无人调用，这里复用输入条外观保持穷举闭合。
            case .filtering: aiCommandBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // P0-2（Plan 09 · M1）：`.clipped()` 与宿主 `masksToBounds` 是同一类错误的两层写法 ——
        // 它把内容裁在视图矩形内，同时也把画在矩形外的投影一并裁掉。文本溢出靠
        // `lineLimit(1)` + `truncationMode` 解决，不靠裁剪整个表层。
        // 所以这里**不再裁切**，只保留满幅对齐，让投影能自然落到宿主预留的缓冲画布上。
    }

    // MARK: - 态 1 · 非焦点卡片：28pt 小药丸

    private var unfocusedPill: some View {
        HStack(spacing: 6) {
            Image(systemName: FFIconResolver.symbol(for: model.iconName))
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
            Text(model.nameText.isEmpty ? model.subText : model.nameText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            if !model.subText.isEmpty && !model.nameText.isEmpty {
                Text(model.subText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    // MARK: - 态 2 · 焦点卡片无选中：左侧目录信息 + 右侧（粘贴?）+ AI

    private var focusedIdleCapsule: some View {
        HStack(spacing: 0) {
            iconGlyph
                .frame(width: Self.iconSlot, height: Self.iconSlot)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.nameText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !model.subText.isEmpty {
                    Text(model.subText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.leading, Self.iconTrailingGap)
            Spacer(minLength: 8)
        }
        .padding(.leading, Self.leadingInset)
    }

    // MARK: - 态 3 · 焦点卡片选中态：缩略图主药丸

    private var focusedSelectedBar: some View {
        HStack(spacing: 0) {
            primaryPill
            Spacer(minLength: 8)
        }
        .padding(.leading, Self.leadingInset)
    }

    /// 主药丸：28pt 缩略图（多选叠图 + 计数徽标）+ 两行精简信息。
    private var primaryPill: some View {
        HStack(spacing: 8) {
            thumbnailStack
            VStack(alignment: .leading, spacing: 1) {
                Text(model.nameText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.subText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        // E01：宽卡必须让文件名自然伸展，只有被右侧圆钮挤到下限时才保底 176pt。
        // 旧写法 maxWidth 也钉 176，1400pt 的卡上文件名照样被硬截断。
        .frame(minWidth: Self.minPillWidth, maxWidth: .infinity, minHeight: 38, alignment: .leading)
    }

    /// 多选叠图：最多 3 张，右下角计数徽标（>=2 才出）。
    private var thumbnailStack: some View {
        ZStack(alignment: .bottomTrailing) {
            ForEach(Array(model.selectedThumbnails.prefix(3).enumerated().reversed()), id: \.offset) { index, image in
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.thumbSize, height: Self.thumbSize)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .offset(x: CGFloat(index) * 4, y: CGFloat(index) * -2)
            }
            if model.selectedCount > 1 {
                Text("\(model.selectedCount)")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(accent))
                    .offset(x: 6, y: 4)
            }
        }
        .frame(width: Self.thumbSize, height: Self.thumbSize)
    }

    // E06（2026-11-28）清理：actionButtons / circleButton / aiButton 三个死视图已移除。
    //
    // 它们是 T08 换皮时的过渡产物 —— 由 SlotMath 算槽位、在 SwiftUI 里画圆钮。
    // 但宿主 hitTest 恒 nil，圆钮的实际命中一直由外壳 AppKit 的 dockActionRow 承担，
    // 于是这三段从上线起就没有任何调用点（全树 grep 只有定义本身）。
    // 槽位几何与文案仍在：FFBottomDockSlotMath + symbol(for:) / title(for:)。
    // MARK: - 态 5 · AI 输入条

    private var aiCommandBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.75, green: 0.36, blue: 0.95))
            Text(model.nameText.isEmpty ? "语义找文件（发票 / 玻璃）或输入「归档」回车…" : model.nameText)
                .font(.system(size: 12))
                .foregroundStyle(model.nameText.isEmpty ? Color.secondary : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .accessibilityLabel("关闭 AI 输入");
        }
        .padding(.horizontal, 14)
    }

    // MARK: - 图标与文案

    @ViewBuilder
    private var iconGlyph: some View {
        if let image = model.iconImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: FFIconResolver.symbol(for: model.iconName))
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.secondary)
        }
    }

    /// 图标一律对齐设计稿 `FlowFinder-底坞交互设计稿-1127.html` 的 ICONS 表（1:1 复刻口径）。
    ///
    /// 三处曾与设计稿不符，已按设计稿纠正：
    /// · `copy` 设计稿画的是两个叠放的圆角方块，不是两页纸 → `square.on.square`；
    /// · `moveTo` 设计稿原本是一条直的右箭头（`arrow.right`），但 N06（2026-12-02）把它改成了
    ///   `folder.badge.plus`，但 R00b（2026-12-03，Plan 05）按用户裁定改回 `arrow.up.right`：
    ///   `folder.badge.plus` 在 15pt 圆钮里会被渲染成「带 + 的文件夹」，与相邻的「新建文件夹」撞形；
    ///   右上箭头 `↗` 表达「挪到别处」，且与同一排的「拷贝」（`square.on.square`）形状差异明显；
    /// · `rename` 设计稿是铅笔描线图标，而 `textformat` 在简体中文环境会被 SF Symbols 本地化成
    ///   两个字面「格式」，圆钮里出现中文文字（真机 zh_CN 实测）→ `pencil.line`。
    /// `paste` 设计稿是单枚剪贴板 → `clipboard`。
    static func symbol(for action: FFBottomDockAction) -> String {
        switch action {
        case .copy: return "square.on.square"
        case .cut: return "scissors"
        case .moveTo: return "arrow.up.right"
        case .trash: return "trash"
        case .share: return "square.and.arrow.up"
        case .showInfo: return "info.circle"
        case .rename: return "pencil.line"
        case .paste: return "clipboard"
        }
    }

    static func title(for action: FFBottomDockAction) -> String {
        switch action {
        case .copy: return "拷贝"
        case .cut: return "剪切"
        case .moveTo: return "移动到…"
        case .trash: return "移至废纸篓"
        case .share: return "分享"
        case .showInfo: return "显示简介"
        case .rename: return "批量重命名…"
        case .paste: return "粘贴"
        }
    }
}
