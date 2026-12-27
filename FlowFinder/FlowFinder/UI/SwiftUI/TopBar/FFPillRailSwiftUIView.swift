import SwiftUI
import AppKit
import Combine

/// 药丸的视觉形态：普通 / 焦点 / 悬停 / 拖文件悬停。
enum FFPillVisualState {
    case normal, focused, hovered, dropHovered
}

/// 单枚药丸（SwiftUI）。
///
/// R1：普通药丸采用零实时折射开销的轻量原生半透明材质，只给焦点 / 悬停 / 投放态
/// 加颜色与柔边。最多一枚焦点药丸使用强调色高光，不再将整排药丸放进
/// GlassEffectContainer 计算实时融合。
struct FFPillChipView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    let spec: FFPillSpec
    let compact: Bool
    let state: FFPillVisualState
    let showsClose: Bool
    var dotDiameter: CGFloat = FFPillRailMath.compactDiameter
    /// 仅当前鼠标实际悬停在该药丸上时才为 true（由局部轻量观察子视图写入）。
    var isHovered: Bool = false
    /// R3：实际绘制宽。56–83pt 的窄胶囊用紧凑但可读的间距，保证图标、完整字形与 × 不互挤。
    var capsuleWidth: CGFloat = .greatestFiniteMagnitude
    /// F02：按下态微缩反馈（0.97），仅保留 0.10s 按下反馈动画。
    var isPressed: Bool = false
    /// 021：28..<48pt 连续中间态（padding 5 / gap 3，辅助图标淡出）。
    var tightCapsule: Bool = false

    var onTap: () -> Void = {}
    var onClose: () -> Void = {}
    /// Wave 3 · W3-3.1：锁定态那枚 `lock.fill` 的点击 —— 直接解锁。
    ///
    /// 与 `onClose` 分开是因为语义不同：关闭是「移除这张卡」，
    /// 解锁是「解除固定但保留卡片」。混用一个闭包会让锁标点下去把卡关掉。
    var onToggleLock: () -> Void = {}

    /// W9B2-3.4：药丸右端 `lock.fill` / `xmark` 的悬停圆底反馈（两枚互斥，共用一个状态）。
    @State private var hoveringAction = false

    private var accent: Color { Color(nsColor: accentStore.color) }
    private var isDark: Bool { colorScheme == .dark }

    private var shape: AnyShape {
        compact ? AnyShape(Circle()) : AnyShape(Capsule())
    }

    /// 圆点态（24pt 及更小缩轨）：未聚焦恒显图标；已聚焦圆点「再次悬停」时图标直接变
    /// ×（锁卡变锁标），再点即关闭 / 解锁。非圆点胶囊始终由 `showsClose` 保留 ×。
    private var isDotCompact: Bool { compact }
    private var usesDenseCapsule: Bool { tightCapsule || (!compact && capsuleWidth < 84) }
    private var contentSpacing: CGFloat { tightCapsule ? 3 : (usesDenseCapsule ? 2 : FFPillRailMath.titleGap) }
    private var leadingPad: CGFloat { usesDenseCapsule ? 5 : FFPillRailMath.horizontalPadding }
    private var trailingPad: CGFloat { (tightCapsule || usesDenseCapsule) ? 5 : FFPillRailMath.horizontalPadding }
    private var actionWidth: CGFloat { usesDenseCapsule ? 12 : FFPillRailMath.closeHitSize }
    private var actionLeadingAdjust: CGFloat {
        usesDenseCapsule ? 1 - contentSpacing : FFPillRailMath.closeGap - FFPillRailMath.titleGap
    }
    /// 021：聚焦圆点常显 ×/锁；非聚焦即使悬停也只显示自身卡片图标。
    private var showsFocusedActionGlyph: Bool { compact && spec.isFocused }
    private var isFocusedActionHovered: Bool { compact && spec.isFocused && isHovered }
    private var compactIconDimension: CGFloat { max(9, min(13.5, dotDiameter * 0.56)) }
    private var dotHoverTint: Color? {
        guard isFocusedActionHovered else { return nil }
        return spec.isLocked ? Color.orange : Color.red
    }

    // 021：确定性子视图测试钩子（不依赖 SwiftUI 实时渲染）。
    var showsFocusedActionGlyphForTesting: Bool { showsFocusedActionGlyph }
    var compactGlyphNameForTesting: String { compactGlyphName }
    var usesDenseCapsuleForTesting: Bool { usesDenseCapsule }
    var isFocusedActionHoveredForTesting: Bool { isFocusedActionHovered }

    var body: some View {
        Button(action: onTap) {
            Group {
                if isDotCompact {
                    compactDotGlyph
                } else {
                    HStack(spacing: contentSpacing) {
                        Image(systemName: FFIconResolver.symbol(for: spec.icon))
                            .font(.system(size: FFPillRailMath.iconSize, weight: .semibold))
                            .foregroundStyle(spec.isFocused
                                             ? Color(nsColor: accentStore.readableForeground())
                                             : (isDark ? Color.white.opacity(0.80) : Color.secondary))
                            .frame(width: FFPillRailMath.iconSlot, height: FFPillRailMath.iconSlot)
                        Text(spec.title)
                            .font(.system(size: FFPillRailMath.titleFontSize, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(spec.isFocused ? Color.primary : (isDark ? Color.white.opacity(0.80) : Color.secondary))
                        if spec.isLocked {
                            Button(action: onToggleLock) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: FFPillRailMath.lockSize, weight: .semibold))
                                    .foregroundStyle(Color.orange)
                                    .frame(width: actionWidth,
                                           height: FFPillRailMath.closeHitSize)
                                    .contentShape(Rectangle())
                                    .background(Circle().fill(hoveringAction ? Color.primary.opacity(0.12) : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .onHover { hoveringAction = $0 }
                            .help("解锁此卡片")
                            .accessibilityLabel("解锁此卡片")
                            .padding(.leading, actionLeadingAdjust)
                            .opacity(tightCapsule ? 0 : 1)
                            .allowsHitTesting(!tightCapsule)
                        } else if showsClose {
                            Button(action: onClose) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(hoveringAction ? Color.primary : Color.secondary)
                                    .frame(width: actionWidth,
                                           height: FFPillRailMath.closeHitSize)
                                    .contentShape(Rectangle())
                                    .background(Circle().fill(hoveringAction ? Color.primary.opacity(0.12) : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .onHover { hoveringAction = $0 }
                            .help("关闭此卡片")
                            .padding(.leading, actionLeadingAdjust)
                            .opacity(tightCapsule ? 0 : 1)
                            .allowsHitTesting(!tightCapsule)
                        }
                    }
                }
            }
            .lineLimit(1)
            .padding(.leading, isDotCompact ? 0 : leadingPad)
            .padding(.trailing, isDotCompact ? 0 : trailingPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(shape)
        }
        .scaleEffect(isPressed ? 0.97 : 1.0)
        .animation(.easeOut(duration: 0.10), value: isPressed)
        .animation(.easeOut(duration: 0.12), value: tightCapsule)
        .buttonStyle(.plain)
        .tint(spec.isFocused ? accent : Color.secondary)
        .background(
            shape.fill(pillSurfaceGradient)
        )
        .overlay {
            shape.stroke(pillBevelStroke, lineWidth: borderWidth)
                .allowsHitTesting(false)
        }
        .shadow(color: pillShadowColor,
                radius: state == .focused ? 3 : (state == .hovered ? 1.5 : 0),
                x: 0,
                y: state == .focused ? 1.5 : (state == .hovered ? 0.75 : 0))
    }

    /// 轻拟物 + 卡片式药丸表面：焦点卡呈微隆起的柔和玻璃键帽（顶亮底稳），非焦点呈克制磨砂片。
    private var pillSurfaceGradient: LinearGradient {
        switch state {
        case .dropHovered:
            return LinearGradient(
                colors: [Color.green.opacity(isDark ? 0.28 : 0.22),
                         Color.green.opacity(isDark ? 0.18 : 0.14)],
                startPoint: .top, endPoint: .bottom
            )
        case .focused:
            if let dotHoverTint {
                return LinearGradient(
                    colors: [dotHoverTint.opacity(isDark ? 0.26 : 0.20),
                             dotHoverTint.opacity(isDark ? 0.16 : 0.12)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.20), accent.opacity(0.22)]
                    : [Color.white.opacity(0.94), Color.white.opacity(0.76)],
                startPoint: .top, endPoint: .bottom
            )
        case .hovered:
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.15), Color.white.opacity(0.10)]
                    : [Color.white.opacity(0.68), Color.white.opacity(0.46)],
                startPoint: .top, endPoint: .bottom
            )
        case .normal:
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.08), Color.white.opacity(0.05)]
                    : [Color.white.opacity(0.36), Color.primary.opacity(0.03)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    /// 轻拟物顶缘高光描边（顶部受光、底部微暗，焦点态融入强调色呼吸边）。
    private var pillBevelStroke: LinearGradient {
        switch state {
        case .dropHovered:
            return LinearGradient(
                colors: [Color.green.opacity(0.75), Color.green.opacity(0.45)],
                startPoint: .top, endPoint: .bottom
            )
        case .focused:
            if let dotHoverTint {
                return LinearGradient(
                    colors: [dotHoverTint.opacity(0.70), dotHoverTint.opacity(0.45)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.36), accent.opacity(0.55)]
                    : [Color.white.opacity(0.95), accent.opacity(0.42)],
                startPoint: .top, endPoint: .bottom
            )
        case .hovered:
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.22), Color.white.opacity(0.08)]
                    : [Color.white.opacity(0.80), Color.black.opacity(0.08)],
                startPoint: .top, endPoint: .bottom
            )
        case .normal:
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.12), Color.white.opacity(0.04)]
                    : [Color.white.opacity(0.55), Color.black.opacity(0.06)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private var pillShadowColor: Color {
        switch state {
        case .focused:
            return isDark ? Color.black.opacity(0.38) : Color.black.opacity(0.10)
        case .hovered:
            return isDark ? Color.black.opacity(0.22) : Color.black.opacity(0.05)
        case .dropHovered, .normal:
            return .clear
        }
    }

    private var borderWidth: CGFloat {
        switch state {
        case .focused, .dropHovered: return 1
        case .hovered: return 0.75
        case .normal: return 0.5
        }
    }

    /// 圆点 glyph 单独封成小属性，显式字体权重满足静态契约，同时避免大 body 类型推断超时。
    @ViewBuilder
    private var compactDotGlyph: some View {
        Image(systemName: compactGlyphName)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: compactIconDimension, height: compactIconDimension)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(compactGlyphColor)
            .accessibilityHidden(true)
    }

    private var compactGlyphName: String {
        if showsFocusedActionGlyph { return spec.isLocked ? "lock.fill" : "xmark" }
        return FFIconResolver.symbol(for: spec.icon)
    }

    private var compactGlyphColor: Color {
        if let dotHoverTint { return dotHoverTint }
        if showsFocusedActionGlyph {
            return Color(nsColor: accentStore.readableForeground())
        }
        return spec.isFocused ? Color(nsColor: accentStore.readableForeground()) : (isDark ? Color.white.opacity(0.80) : Color.secondary)
    }
}

/// R1：每枚药丸独立的轻量悬停观察边界。
/// 只把 hoverState 中「与自身 id 对应」的 Bool 变化落到本视图的局部 @State；
/// 根视图 FFPillRailSwiftUIView 不订阅 hoverState，因此划过 25 枚药丸时为 0 次根 body
/// 重算、0 次 FFPillRailLayout.compute。
private struct FFPillRailHoverBoundChip: View {
    let spec: FFPillSpec
    let compact: Bool
    let tightCapsule: Bool
    let baseState: FFPillVisualState
    let capsuleWidth: CGFloat
    let dotDiameter: CGFloat
    let isPressed: Bool
    let hoverState: FFPillRailHoverState
    let onSelectPill: (String) -> Void
    let onClosePill: (String) -> Void
    let onToggleLock: (String) -> Void

    @State private var isHovered = false
    @State private var isBindingCardHovered = false

    private var effectiveState: FFPillVisualState {
        if baseState == .dropHovered { return .dropHovered }
        if spec.isFocused { return .focused }
        if isHovered || isBindingCardHovered { return .hovered }
        return .normal
    }

    var body: some View {
        FFPillChipView(spec: spec,
                       compact: compact,
                       state: effectiveState,
                       showsClose: spec.canClose && (spec.isFocused || isHovered),
                       dotDiameter: dotDiameter,
                       isHovered: isHovered,
                       capsuleWidth: capsuleWidth,
                       isPressed: isPressed,
                       tightCapsule: tightCapsule,
                       onTap: { onSelectPill(spec.id) },
                       onClose: { onClosePill(spec.id) },
                       onToggleLock: { onToggleLock(spec.id) })
            .onReceive(hoverState.$hoveredID
                .map { $0 == spec.id }
                .removeDuplicates()) { inside in
                isHovered = inside
            }
            .onReceive(hoverState.$externalID
                .map { $0 == spec.id }
                .removeDuplicates()) { inside in
                isBindingCardHovered = inside
            }
    }
}

/// 药丸指示条的 SwiftUI 主体。
///
/// R1：普通药丸为轻量原生半透明控件，不再使用 GlassEffectContainer 做整排实时融合。
/// 悬停状态只由局部子视图观察；顶层只读取几何属性。
struct FFPillRailSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    /// Plan 10B-Fix · T4：可见视口外框要按外观选底与描边（深浅两态辨识度都 ≥3:1）。
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }
    /// 02-A：所有运行时悬停零横向位移；保留旧形参只为布局纯函数兼容。
    private var expandedPillID: String? { nil }

    let pills: [FFPillSpec]
    let compact: Bool
    let railHeight: CGFloat
    let scrollOffset: CGFloat
    /// R1：只作为普通引用透传给局部子视图，顶层不订阅，不触发根视图重算。
    let hoverState: FFPillRailHoverState
    let dropHoverPillID: String?
    /// F02：正在被拖拽的药丸 id（本体隐身，改由 ghost 跟随光标）。
    var draggedPillID: String? = nil
    /// F02：被拖药丸相对原位的实时位移。
    /// F02：拖拽中的插入位（其他药丸据此让位并画强调色插入线）。
    var dragInsertionIndex: Int? = nil
    /// F02：按下态药丸 id（0.97 微缩反馈）。
    var pressedPillID: String? = nil
    /// 10C-R2 · 1.1：轨道可用宽度。0 = 不收缩（旧行为，单测/装配期）。
    var availableWidth: CGFloat = 0
    var lockedPillWidths: [String: CGFloat]? = nil
    var dotDiameter: CGFloat = FFPillRailMath.compactDiameter
    var dotGap: CGFloat = FFPillRailMath.pillGap
    var showsAddButton: Bool = true
    var tightCapsule: Bool = false
    var liftedOriginPillID: String? = nil
    var pillGhostIndex: Int? = nil
    var linkedDragPillID: String? = nil
    var linkedDragOffsetX: CGFloat = 0
    var linkedPillTargetIndex: Int? = nil
    var linkedInsertionIndex: Int? = nil

    var onSelectPill: (String) -> Void = { _ in }
    var onClosePill: (String) -> Void = { _ in }
    /// Wave 3 · W3-3.1：点锁定药丸上的 `lock.fill` → 解锁（保留卡片，只解固定）。
    var onToggleLock: (String) -> Void = { _ in }
    var onAddCard: () -> Void = {}

    private var accent: Color { Color(nsColor: accentStore.color) }

    private var pillHeight: CGFloat {
        compact ? dotDiameter : FFPillRailMath.pillHeight
    }

    private var effectiveGap: CGFloat { compact ? dotGap : FFPillRailMath.pillGap }

    /// 仅几何字段的等价比较，供固定宿主在无变化时短路刷新。
    func geometryEquals(_ other: FFPillRailSwiftUIView) -> Bool {
        guard pills == other.pills, compact == other.compact,
              railHeight == other.railHeight, scrollOffset == other.scrollOffset,
              tightCapsule == other.tightCapsule,
              liftedOriginPillID == other.liftedOriginPillID,
              pillGhostIndex == other.pillGhostIndex,
              linkedDragPillID == other.linkedDragPillID,
              linkedPillTargetIndex == other.linkedPillTargetIndex,
              linkedInsertionIndex == other.linkedInsertionIndex,
              dropHoverPillID == other.dropHoverPillID,
              draggedPillID == other.draggedPillID,
              dragInsertionIndex == other.dragInsertionIndex,
              pressedPillID == other.pressedPillID else { return false }
        return abs(availableWidth - other.availableWidth) < 0.25
            && abs(dotDiameter - other.dotDiameter) < 0.25
            && abs(dotGap - other.dotGap) < 0.25
            && abs(linkedDragOffsetX - other.linkedDragOffsetX) < 0.25
            && showsAddButton == other.showsAddButton
            && lockedWidthsSignature == other.lockedWidthsSignature
    }

    var lockedWidthsSignature: String {
        guard let lockedPillWidths, !lockedPillWidths.isEmpty else { return "-" }
        return lockedPillWidths.keys.sorted().map { key in
            "\(key):\(Int(((lockedPillWidths[key] ?? 0) * 2).rounded()))"
        }.joined(separator: ",")
    }

    private var layout: FFPillRailLayout {
        FFPillRailLayout.compute(pills: pills,
                                 compact: compact,
                                 railHeight: railHeight,
                                 scrollOffset: scrollOffset,
                                 availableWidth: availableWidth,
                                 expandedPillID: expandedPillID,
                                 lockedPillWidths: lockedPillWidths,
                                 dotDiameter: dotDiameter,
                                 dotGap: dotGap,
                                 showsAddButton: showsAddButton)
    }

    /// 命中层与宿主共用的**同一份**绘制几何。
    var resolvedLayout: FFPillRailLayout { layout }

    private var bleed: CGFloat {
        max(0, min(FFPillRailMath.glassBleed, (railHeight - pillHeight) / 2))
    }

    var body: some View {
        // 单次求解，复用同一份几何给外框 / 列表 / ⊕，避免 body 内重复调用 compute。
        let computedLayout = layout
        let frames = computedLayout.pillFrames
        ZStack(alignment: .topLeading) {
            // 1.4：锁定卡左置独立分框。
            ForEach(Array(computedLayout.lockedGroupFrames.enumerated()), id: \.offset) { _, locked in
                Capsule()
                    .fill(isDark
                          ? Color.orange.opacity(0.10)
                          : Color.orange.opacity(0.08))
                    .overlay(
                        Capsule().strokeBorder(Color.orange.opacity(isDark ? 0.45 : 0.38),
                                                lineWidth: FFPillRailMath.viewportBorderWidth)
                    )
                    .frame(width: locked.width, height: locked.height)
                    .offset(x: locked.minX, y: locked.minY)
            }

            // 分段外框：轻拟物微凹槽（顶部微暗内影 + 底部微光托底 + 克制强调边），衬托内部微隆起药丸。
            ForEach(Array(computedLayout.viewportFrames.enumerated()), id: \.offset) { _, viewport in
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: isDark
                                ? [Color.black.opacity(0.24), Color.white.opacity(0.05)]
                                : [Color.black.opacity(0.065), Color.white.opacity(0.22)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .overlay(Capsule().fill(accent.opacity(isDark ? 0.08 : 0.05)))
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: isDark
                                    ? [Color.black.opacity(0.35), accent.opacity(0.42)]
                                    : [Color.black.opacity(0.11), Color.white.opacity(0.75)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: FFPillRailMath.viewportBorderWidth
                        )
                    )
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(x: viewport.minX, y: viewport.minY)
            }

            // R1：原生 HStack 承载轻量半透明药丸，替代整排 GlassEffectContainer。
            // R3：连续缩放时不再对药丸宽度做粘滞动画，拖窗 1:1 瞬时跟手。
            HStack(spacing: effectiveGap) {
                ForEach(Array(pills.enumerated()), id: \.element.id) { index, spec in
                    if frames.indices.contains(index) {
                        let isLinkedDragged = linkedDragPillID == spec.id
                        FFPillRailHoverBoundChip(spec: spec,
                                                 compact: compact,
                                                 tightCapsule: tightCapsule,
                                                 baseState: baseState(for: spec),
                                                 capsuleWidth: frames[index].width,
                                                 dotDiameter: dotDiameter,
                                                 isPressed: pressedPillID == spec.id,
                                                 hoverState: hoverState,
                                                 onSelectPill: onSelectPill,
                                                 onClosePill: onClosePill,
                                                 onToggleLock: onToggleLock)
                            .frame(width: frames[index].width, height: frames[index].height)
                            // 021：lifted-origin 虚线低透明占位。
                            .opacity(isLinkedDragged ? 1
                                     : ((draggedPillID == spec.id || liftedOriginPillID == spec.id) ? 0.28 : 1))
                            .overlay {
                                if !isLinkedDragged,
                                   draggedPillID == spec.id || liftedOriginPillID == spec.id {
                                    Capsule(style: .continuous)
                                        .strokeBorder(accent.opacity(0.55),
                                                      style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                }
                            }
                            .offset(x: isLinkedDragged
                                    ? linkedDragOffsetX
                                    : linkedSiblingShift(for: index, frames: frames))
                            .zIndex(isLinkedDragged ? 10 : 0)
                            .shadow(color: isLinkedDragged ? Color.black.opacity(0.22) : Color.clear,
                                    radius: isLinkedDragged ? 8 : 0,
                                    x: 0, y: isLinkedDragged ? 3 : 0)
                            .animation(.spring(response: 0.28, dampingFraction: 0.82),
                                       value: linkedPillTargetIndex)
                            .animation(.spring(response: 0.28, dampingFraction: 0.82),
                                       value: linkedInsertionIndex)
                            .animation(draggedPillID == nil
                                       ? Animation.easeOut(duration: 0.12) : nil,
                                       value: frames[index].width)
                    }
                }
            }
            .frame(height: pillHeight, alignment: .leading)
            // 水平安全边界：药丸严格被约束在可用轨道内，不压住两侧锚点。
            .frame(maxWidth: availableWidth > 1 ? availableWidth : .infinity, alignment: .leading)
            .clipped()
            .offset(x: FFPillRailMath.railPaddingH - scrollOffset,
                    y: (railHeight - pillHeight) / 2)

            // F02：拖拽插入指示线（强调色 2pt 圆角条）。
            if linkedDragPillID == nil,
               let insertion = dragInsertionIndex, draggedPillID != nil, !compact {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(accent.opacity(0.85))
                    .frame(width: 2, height: pillHeight)
                    .offset(x: insertionX(insertion, frames: frames),
                            y: (railHeight - pillHeight) / 2)
            }

            if showsAddButton {
                Button(action: onAddCard) {
                    Image(systemName: "plus")
                        .font(.system(size: FFPillRailMath.iconSize, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .frame(width: computedLayout.addFrame.width, height: computedLayout.addFrame.height)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(FFGlassTone.interactive(), in: .circle)
                .help("新建目录卡片 (⌘T)")
                .offset(x: computedLayout.addFrame.minX, y: computedLayout.addFrame.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// F02：插入位 -> 指示线 X（落在两枚药丸之间；末位贴最后一枚右沿）。
    private func insertionX(_ insertion: Int, frames: [CGRect]) -> CGFloat {
        guard !frames.isEmpty else { return FFPillRailMath.railPaddingH - scrollOffset }
        if insertion <= 0 { return frames[0].minX - effectiveGap / 2 - 1 }
        if insertion >= frames.count { return frames[frames.count - 1].maxX + effectiveGap / 2 }
        return frames[insertion].minX - effectiveGap / 2 - 1
    }

    private func linkedSiblingShift(for index: Int, frames: [CGRect]) -> CGFloat {
        guard frames.indices.contains(index) else { return 0 }
        if let draggedID = linkedDragPillID,
           let sourceIndex = pills.firstIndex(where: { $0.id == draggedID }),
           let target = linkedPillTargetIndex,
           frames.indices.contains(sourceIndex) {
            let pitch = frames[sourceIndex].width + effectiveGap
            if sourceIndex < target, index > sourceIndex, index <= target { return -pitch }
            if sourceIndex > target, index >= target, index < sourceIndex { return pitch }
            return 0
        }
        if let target = linkedInsertionIndex {
            let pitch = (frames.first?.width ?? 68) + effectiveGap
            return index >= target ? pitch : 0
        }
        return 0
    }

    private func baseState(for spec: FFPillSpec) -> FFPillVisualState {
        if dropHoverPillID == spec.id { return .dropHovered }
        if spec.isFocused { return .focused }
        return .normal
    }
}
