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
    static let diameter: CGFloat = 26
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

    var body: some View {
        Button(action: onToggle) {
            ZStack {
                Circle()
                    .fill(isPanelOpen ? Color(nsColor: FFAccent.current).opacity(0.16) : Color.clear)
                ring
                glyph
                if case .running(_, let count, _) = state, count > 1 {
                    countBadge(count)
                }
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .scaleEffect(flashScale)
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: .circle)
        .help(helpText)
        .accessibilityLabel(helpText)
        .onChange(of: state) { _, newValue in
            if case .finished = newValue { playFinishedFlash() }
        }
        .onAppear {
            if case .running(_, _, true) = state { startIndeterminateSpin() }
        }
    }

    // MARK: - 环

    @ViewBuilder private var ring: some View {
        switch state {
        case .idle:
            Circle().strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
        case .running(let progress, _, let indeterminate):
            if indeterminate {
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Color(nsColor: FFAccent.current),
                            style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(indeterminateRotation))
            } else {
                ZStack {
                    Circle().strokeBorder(Color.secondary.opacity(0.22), lineWidth: Self.ringWidth)
                    Circle()
                        .trim(from: 0, to: max(0.02, min(1, progress)))
                        .stroke(Color(nsColor: FFAccent.current),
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
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        case .running:
            EmptyView()
        case .finished:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Self.successColor)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Self.failureColor)
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 2)
            .frame(minWidth: 11, minHeight: 11)
            .background(Capsule().fill(Color(nsColor: FFAccent.current)))
            .offset(x: 8, y: 8)
    }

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