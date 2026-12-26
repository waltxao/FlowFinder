import SwiftUI
import AppKit

/// N06（2026-12-02）：顶栏任务环。
///
/// 为什么不是「再来一条底部进度条」：底部那条横贯整窗的进度条会挤压卡片舞台高度，
/// 拖拽时整块布局跟着抖；任务本质是「后台在跑什么」，属于状态而不是布局，
/// 所以收进顶栏一枚 26pt 的环，点开才展开明细。
///
/// 五态（计划 N06 原文）：
/// 1. 空闲：微灰环 + `arrow.up.arrow.down`
/// 2. 进行中：12 点起顺时针 2.2pt FFAccent 进度环；多任务右下 12pt 数字角标；
///    进度不可估算（total == 0）时改为旋转的不确定弧
/// 3. 全部完成瞬间：macOS 绿 + ✓，1.0 → 1.12 → 1.0 微弹跳，保持 2.8s 后淡回空闲
/// 4. 失败：红环 + !
/// 5. 面板展开：轻强调色底晕
enum FFTaskRingState: Equatable {
    case idle
    case running(progress: Double, activeCount: Int, indeterminate: Bool)
    case finished
    case failed

    /// 由聚合快照解析。失败优先于「全部完成」——一次失败不该被后续成功洗掉。
    static func resolve(summary: FFTaskSummary, hasFailure: Bool) -> FFTaskRingState {
        if summary.activeCount > 0 {
            return .running(progress: summary.progress,
                            activeCount: summary.activeCount,
                            indeterminate: summary.progress <= 0)
        }
        if hasFailure { return .failed }
        return summary.hasTasks ? .finished : .idle
    }
}

/// 26×26pt 玻璃圆钮 + 任务环。
struct FFTaskRingButton: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    /// Plan 10C-R3 · A4（2026-12-09 用户裁定）：直径 26 → **30pt**，与右侧其余 4 枚圆钮
    /// 100% 等大（旧值 26 让任务钮在 5 枚里「矮一档」，视觉上像漏了一个）。
    static let diameter: CGFloat = 30
    /// 进度环半径相对按钮半径的**内缩量**（计划原文 3.5pt）。
    ///
    /// 为什么会有一条内缩：30pt 圆钮里若让环贴着按钮边缘走，玻璃折射的亮边会与
    /// 进度弧描边重叠成一圈糊边；内缩 3.5pt 后弧线落在玻璃「实心区」上，读得清。
    static let ringInset: CGFloat = 3.5
    static let ringWidth: CGFloat = 2.2
    static let finishedHoldSeconds: Double = 2.8

    var isPanelOpen: Bool = false
    var onToggle: () -> Void = {}

    @ObservedObject private var service = FFTaskService.shared
    @ObservedObject private var scheduler = TaskSchedulerManager.shared

    /// 完成态弹跳：1.0 → 1.12 → 1.0。
    @State private var flashScale: CGFloat = 1
    /// 完成态只闪 2.8s，之后回到空闲环（历史仍留在面板里）。
    @State private var finishedFlashActive = false
    @State private var indeterminateRotation: Double = 0

    private var summary: FFTaskSummary {
        FFTaskPresence.summary(appTasks: service.tasks, systemTasks: scheduler.allTasks)
    }

    private var hasFailure: Bool {
        service.tasks.contains(where: Self.isFailed) || scheduler.allTasks.contains(where: Self.isFailed)
    }

    private static func isFailed(_ task: FFTask) -> Bool {
        if case .failed = task.state { return true }
        return false
    }

    private static func isFailed(_ task: TaskInfo) -> Bool {
        task.status == .failed
    }

    private var state: FFTaskRingState {
        let resolved = FFTaskRingState.resolve(summary: summary, hasFailure: hasFailure)
        if case .finished = resolved, !finishedFlashActive { return .idle }
        return resolved
    }

    private var helpText: String {
        switch state {
        case .idle:
            return "文件任务（暂无进行中的任务）"
        case .running(_, let count, _):
            return "文件任务（\(count) 项进行中）"
        case .finished:
            return "文件任务（全部完成）"
        case .failed:
            return "文件任务（有失败项）"
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let isDark = colorScheme == .dark
        Button(action: onToggle) {
            ZStack {
                Circle()
                    .fill(isPanelOpen
                          ? Color(nsColor: accentStore.color).opacity(0.18)
                          : (isHovered ? Color.primary.opacity(isDark ? 0.08 : 0.04) : Color.clear))
                ring
                glyph
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .scaleEffect(flashScale * (isHovered ? 1.03 : 1.0))
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: .circle)
        .overlay(
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: isDark
                            ? [Color.white.opacity(isPanelOpen ? 0.34 : 0.22), Color.black.opacity(0.28)]
                            : [Color.white.opacity(0.92), Color.black.opacity(0.11)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.08),
                radius: isHovered ? 2.5 : 1.5, x: 0, y: 1)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .help(helpText)
        .accessibilityLabel(helpText)
        .onChange(of: state) { _, newValue in
            if case .finished = newValue { playFinishedFlash() }
            // **W9B2-3.7**：运行态切到不确定进度时，必须在这里补触发旋转 ——
            // 旧实现只在 .onAppear 调 startIndeterminateSpin()，启动时 99% 处于
            // .idle，后续 state 变到 .running(_, _, indeterminate: true) 时圆环不会转！
            if case .running(_, _, true) = newValue {
                startIndeterminateSpin()
            } else {
                indeterminateRotation = 0
            }
        }
        .onAppear {
            if case .running(_, _, true) = state { startIndeterminateSpin() }
        }
    }

    // MARK: - 环

    /// 进度环。
    ///
    /// Plan 10C-R3 · A4：整条环按 `ringInset`（3.5pt）向内缩 —— 30pt 钮里贴边走会与
    /// 玻璃折射亮边叠成一圈糊边，内缩后弧线落在玻璃实心区上。
    /// 用 `.padding(ringInset)` 而不是改 `Circle` 的 frame：`strokeBorder` 本身不带
    /// 布局尺寸，padding 是唯一能让「描边外沿」也一起内缩的写法。
    @ViewBuilder private var ring: some View {
        ringShape.padding(Self.ringInset)
    }

    @ViewBuilder private var ringShape: some View {
        switch state {
        case .idle:
            // Plan 10C-R3 · F3：空闲态**不画任何内圈描边**。
            //
            // 旧实现在 30pt 玻璃圆钮里再套一枚 1pt 灰环，内缩 3.5pt 后读作
            //「一环套一环」——真机 4× 放大图上像按钮坏了。空闲态本来就没有进度可言，
            // 外圈的 `.glassEffect(.regular.interactive(), in: .circle)` 已经足够定界，
            // 这里只留居中 `arrow.up.arrow.down`（13pt Medium，见 `glyph`）。
            EmptyView()
        case .running(let progress, _, let indeterminate):
            if indeterminate {
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Color(nsColor: accentStore.color),
                            style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(indeterminateRotation))
            } else {
                ZStack {
                    Circle().strokeBorder(Color.secondary.opacity(0.22), lineWidth: Self.ringWidth)
                    Circle()
                        .trim(from: 0, to: max(0.02, min(1, progress)))
                        .stroke(Color(nsColor: accentStore.color),
                                style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        case .finished:
            Circle().strokeBorder(Self.successColor, lineWidth: Self.ringWidth)
        case .failed:
            Circle().strokeBorder(Self.failureColor, lineWidth: Self.ringWidth)
        }
    }

    @ViewBuilder private var glyph: some View {
        switch state {
        case .idle:
            // Plan 10C-R3 · A4：空闲态居中显示 `arrow.up.arrow.down` 13pt Medium。
            // 旧值 10pt semibold —— 30pt 钮里读作一个过小的箭头缩在正中。
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        case .running(_, let count, _):
            // Plan 10C-R3 · A4：运行态**圆心正中**显示任务数（11pt Bold 等宽数字）。
            // 用 `.monospacedDigit()` 而不是固定 `size:`：2 位数变 1 位数时数字宽度
            // 不跳动，圆环里的光学重心不会左右晃。
            Text("\(count)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(Color(nsColor: accentStore.color))
        case .finished:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Self.successColor)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Self.failureColor)
        }
    }

    // Plan 10C-R3 · A4：`countBadge(_:)` 已删除 —— 任务数移入圆心（见 `glyph` 的
    // `.running(_, let count, _)` 分支）。不再有「右下角外飘 8pt」的角标。

    // MARK: - 动效

    private func playFinishedFlash() {
        finishedFlashActive = true
        withAnimation(.easeOut(duration: 0.16)) { flashScale = 1.12 }
        withAnimation(.easeInOut(duration: 0.22).delay(0.16)) { flashScale = 1.0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishedHoldSeconds) {
            withAnimation(.easeOut(duration: 0.25)) { finishedFlashActive = false }
        }
    }

    private func startIndeterminateSpin() {
        indeterminateRotation = 0
        withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
            indeterminateRotation = 360
        }
    }

    /// macOS 系统绿 / 系统红（srgb 原值），面板里也复用这两个 NSColor。
    static let successColorNS = FFDesign.Color.srgb(0.204, 0.780, 0.349)
    static let failureColorNS = FFDesign.Color.srgb(1.0, 0.231, 0.188)
    static let successColor = Color(nsColor: successColorNS)
    static let failureColor = Color(nsColor: failureColorNS)
}
