import SwiftUI
import AppKit

/// 药丸的视觉形态：普通 / 焦点 / 悬停 / 拖文件悬停。
enum FFPillVisualState {
    case normal, focused, hovered, dropHovered
}

/// 单枚药丸（SwiftUI）。
///
/// 只有 `focused` 与 `dropHovered` 会给玻璃上色（accent 30% / 绿 55% tint），
/// 其余靠 `glassEffect` 本身的材质表达，避免每个状态都叠一层硬描边。
struct FFPillChipView: View {
    let spec: FFPillSpec
    let compact: Bool
    let state: FFPillVisualState
    let showsClose: Bool
    /// F02：按下态微缩反馈（0.97）。
    var isPressed: Bool = false

    var onTap: () -> Void = {}
    var onClose: () -> Void = {}

    private var accent: Color { Color(nsColor: FFAccent.current) }

    private var shape: AnyShape {
        compact ? AnyShape(Circle()) : AnyShape(Capsule())
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: FFPillRailMath.titleGap) {
                // D00（2026-11-27）：SF Symbol 的墨迹宽（15–18pt）远大于名义字号 12，
                // 不给固定槽位它就会把短标题「设置」挤成「…」。槽宽与
                // `FFPillRailMath.iconSlot` 同一常量，宽度公式与实际排版才对齐。
                Image(systemName: FFIconResolver.symbol(for: spec.icon))
                    .font(.system(size: FFPillRailMath.iconSize, weight: .medium))
                    .foregroundStyle(spec.isFocused ? accent : Color.secondary)
                    .frame(width: FFPillRailMath.iconSlot, height: FFPillRailMath.iconSlot)
                if !compact {
                    Text(spec.title)
                        .font(.system(size: FFPillRailMath.titleFontSize, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(spec.isFocused ? Color.primary : Color.secondary)
                    if spec.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: FFPillRailMath.lockSize, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                    if showsClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .frame(width: FFPillRailMath.closeHitSize,
                                       height: FFPillRailMath.closeHitSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("关闭此卡片")
                        // F02：宽度真源只给关闭钮留 closeGap(3)，而 HStack 的统一 spacing 是
                        // titleGap(5)；差这 2pt 就会把标题挤成「t…」。这里补回负间距，
                        // 让 SwiftUI 的实际排版与 FFPillRailMath.pillWidth 逐点一致。
                        .padding(.leading, FFPillRailMath.closeGap - FFPillRailMath.titleGap)
                    }
                }
            }
            .lineLimit(1)
            .padding(.leading, FFPillRailMath.horizontalPadding)
            .padding(.trailing, compact ? FFPillRailMath.horizontalPadding : FFPillRailMath.closeTrailingInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(shape)
        }
        .scaleEffect(isPressed ? 0.97 : 1.0)
        .animation(.easeOut(duration: 0.10), value: isPressed)
        .buttonStyle(.plain)
        .tint(spec.isFocused ? accent : Color.secondary)
        .glassEffect(glass, in: shape)
        .help(spec.title)
    }

    private var glass: Glass {
        switch state {
        case .dropHovered:
            return .regular.tint(Color.green.opacity(0.55)).interactive()
        case .focused:
            return .regular.tint(accent.opacity(0.30)).interactive()
        default:
            return .regular.interactive()
        }
    }
}

/// 药丸指示条的 SwiftUI 主体。
///
/// 三件要表达的东西：① 所有可见卡的药丸被一个共享玻璃外框包住；
/// ② 相邻药丸的玻璃自动融合；③ 末尾常驻 ⊕ 新建钮。
///
/// **关键实现约束（踩过坑）**：药丸必须放在 `GlassEffectContainer` 里的 `HStack`
/// 自然排版，玻璃才会融合；绝不能给容器内的子视图逐个加 `.offset` ——
/// 容器会自行重排子视图，offset 被二次叠加，表现为药丸上下分离。
/// 外框与 ⊕ 不在容器内，可以安全用 offset 绝对定位。
struct FFPillRailSwiftUIView: View {
    let pills: [FFPillSpec]
    let compact: Bool
    let railHeight: CGFloat
    let scrollOffset: CGFloat
    let hoveredPillID: String?
    let dropHoverPillID: String?
    /// F02：正在被拖拽的药丸 id（本体隐身，改由 ghost 跟随光标）。
    var draggedPillID: String? = nil
    /// F02：被拖药丸相对原位的实时位移。
    var draggedPillOffset: CGSize = .zero
    /// F02：拖拽中的插入位（其他药丸据此让位并画强调色插入线）。
    var dragInsertionIndex: Int? = nil
    /// F02：按下态药丸 id（0.97 微缩反馈）。
    var pressedPillID: String? = nil

    var onSelectPill: (String) -> Void = { _ in }
    var onClosePill: (String) -> Void = { _ in }
    var onHoverPill: (String?) -> Void = { _ in }
    var onAddCard: () -> Void = {}

    private var accent: Color { Color(nsColor: FFAccent.current) }

    private var pillHeight: CGFloat {
        compact ? FFPillRailMath.compactDiameter : FFPillRailMath.pillHeight
    }

    private var layout: FFPillRailLayout {
        FFPillRailLayout.compute(pills: pills,
                                 compact: compact,
                                 railHeight: railHeight,
                                 scrollOffset: scrollOffset)
    }

    /// M3（Plan 09.1）· 玻璃画布余量：取 `glassBleed` 与「轨道自身余量」的小值。
    ///
    /// 轨道高 30pt、药丸 24pt，双行之间只剩 3pt —— 硬写 6pt 会把容器撑出宿主。
    /// 取小值保证「画布始终落在轨道内」，任何窗口高度下都不会反向切边。
    private var bleed: CGFloat {
        max(0, min(FFPillRailMath.glassBleed, (railHeight - pillHeight) / 2))
    }

    var body: some View {
        let frames = layout.pillFrames
        ZStack(alignment: .topLeading) {
            // 分段外框：每段只框住连续可见的一组药丸。隐藏药丸是硬边界，
            // 绝不允许一段外框横跨过去（用户 2026-11-27 指出「吞入 3+ 枚」）。
            ForEach(Array(layout.viewportFrames.enumerated()), id: \.offset) { _, viewport in
                Capsule()
                    .fill(accent.opacity(0.10))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.28),
                                                   lineWidth: FFPillRailMath.viewportBorderWidth))
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(x: viewport.minX, y: viewport.minY)
            }

            GlassEffectContainer(spacing: FFPillRailMath.pillGap) {
                HStack(spacing: FFPillRailMath.pillGap) {
                    ForEach(Array(pills.enumerated()), id: \.element.id) { index, spec in
                        if frames.indices.contains(index) {
                            FFPillChipView(spec: spec,
                                           compact: compact,
                                           state: state(for: spec),
                                           showsClose: showsClose(for: spec),
                                           isPressed: pressedPillID == spec.id,
                                           onTap: { onSelectPill(spec.id) },
                                           onClose: { onClosePill(spec.id) })
                                .frame(width: frames[index].width, height: frames[index].height)
                                // F02：被拖药丸本体隐身、占位保留 —— 布局不塌，
                                // 由外层 ghost 跟随光标（容器内禁 offset，见文件头约束）。
                                .opacity(draggedPillID == spec.id ? 0 : 1)
                                .onHover { inside in onHoverPill(inside ? spec.id : nil) }
                        }
                    }
                }
                // M3（Plan 09.1）· 玻璃呼吸余量移进容器内部。
                //
                // 真机缺陷：`GlassEffectContainer` 被 `.frame(height: pillHeight)` 锁死在
                // 药丸**内容高度**上 —— 药丸边缘的折射光晕与拖拽 Ghost 的 `radius: 10, y: 3`
                // 阴影都画在这条矩形之外，上下各被压一条水平切线。
                // 现在容器自带上下 `glassBleed` 透明画布（布局仍按 pillHeight 排），
                // 溢出的部分落在宿主透明区，光晕与阴影完整。
                .padding(.vertical, bleed)
                .frame(height: pillHeight)
            }
            .frame(height: pillHeight + bleed * 2, alignment: .leading)
            // 布局中轴不变：容器多了 bleed×2 画布，用等量负 offset 把药丸压回原视觉行。
            .offset(x: FFPillRailMath.railPaddingH - scrollOffset,
                    y: (railHeight - pillHeight) / 2 - bleed)

            // F02：拖拽插入指示线（强调色 2pt 圆角条），落在将被插入的位置。
            if let insertion = dragInsertionIndex, draggedPillID != nil, !compact {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(accent.opacity(0.85))
                    .frame(width: 2, height: pillHeight)
                    .offset(x: insertionX(insertion, frames: frames),
                            y: (railHeight - pillHeight) / 2)
            }

            // F02：被拖药丸的 ghost —— 1:1 跟随光标、微抬阴影、轻微放大。
            if let draggedID = draggedPillID,
               let index = pills.firstIndex(where: { $0.id == draggedID }),
               frames.indices.contains(index) {
                let spec = pills[index]
                FFPillChipView(spec: spec,
                               compact: compact,
                               state: .focused,
                               showsClose: false,
                               isPressed: false,
                               onTap: {},
                               onClose: {})
                    .frame(width: frames[index].width, height: frames[index].height)
                    .scaleEffect(1.04)
                    .shadow(color: Color.black.opacity(0.28), radius: 10, y: 3)
                    .offset(x: frames[index].minX + draggedPillOffset.width,
                            y: frames[index].minY + draggedPillOffset.height)
                    .allowsHitTesting(false)
            }

            Button(action: onAddCard) {
                Image(systemName: "plus")
                    .font(.system(size: FFPillRailMath.iconSize, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .frame(width: layout.addFrame.width, height: layout.addFrame.height)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(FFGlassTone.interactive(), in: .circle)
            .help("新建目录卡片 (⌘T)")
            .offset(x: layout.addFrame.minX, y: layout.addFrame.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// F02：插入位 -> 指示线 X（落在两枚药丸之间；末位贴最后一枚右沿）。
    private func insertionX(_ insertion: Int, frames: [CGRect]) -> CGFloat {
        guard !frames.isEmpty else { return FFPillRailMath.railPaddingH - scrollOffset }
        if insertion <= 0 { return frames[0].minX - FFPillRailMath.pillGap / 2 - 1 }
        if insertion >= frames.count { return frames[frames.count - 1].maxX + FFPillRailMath.pillGap / 2 }
        return frames[insertion].minX - FFPillRailMath.pillGap / 2 - 1
    }

    private func showsClose(for spec: FFPillSpec) -> Bool {
        guard !compact, spec.canClose else { return false }
        return spec.isFocused || hoveredPillID == spec.id
    }

    private func state(for spec: FFPillSpec) -> FFPillVisualState {
        if dropHoverPillID == spec.id { return .dropHovered }
        if spec.isFocused { return .focused }
        if hoveredPillID == spec.id { return .hovered }
        return .normal
    }
}