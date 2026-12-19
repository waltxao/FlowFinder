import SwiftUI
import AppKit

/// N06（2026-12-02）：顶栏任务环点开的任务面板。
///
/// 为什么不用 `List`：`List` 的行高与内边距由 AppKit 表格接管，
/// 这里的行是「图标 + 标题 + 副标题 + 三个小按钮」的自定义布局，
/// 用 `List` 只会被反复顶回默认样式；改用 `ScrollView + LazyVStack`。
struct FFTaskPopoverSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    static let width: CGFloat = 344
    static let maxHeight: CGFloat = 460

    @ObservedObject private var service = FFTaskService.shared
    @ObservedObject private var scheduler = TaskSchedulerManager.shared

    /// 展开详情的内联抽屉：一次只开一条，避免面板被撑爆。
    @State private var expandedTaskID: String?

    private var activeTasks: [FFTask] { service.tasks.filter(\.isActive) }
    private var finishedTasks: [FFTask] {
        service.tasks.filter { !$0.isActive }.sorted {
            ($0.finishedAt ?? $0.startedAt) > ($1.finishedAt ?? $1.startedAt)
        }
    }
    private var systemTasks: [TaskInfo] { scheduler.allTasks }

    private var hasAnything: Bool {
        !service.tasks.isEmpty || !systemTasks.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if hasAnything {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !activeTasks.isEmpty || !systemTasks.isEmpty {
                            sectionTitle("进行中")
                            ForEach(activeTasks) { task in
                                activeRow(task)
                            }
                            ForEach(systemTasks) { task in
                                systemRow(task)
                            }
                        }
                        if !finishedTasks.isEmpty {
                            sectionTitle("最近任务")
                            ForEach(finishedTasks) { task in
                                finishedRow(task)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: Self.maxHeight - 52)
            } else {
                emptyState
            }
        }
        .frame(width: Self.width)
        // W5-0.5：**删除内层材质**。
        //
        // 外层 `FFGlassPopover` 已是 16pt 连续圆角液态玻璃；这里再铺一层 `.regularMaterial`
        // 会在圆角壳里长出一个**直角实心方框**（实拍图里最刺眼的一处）。
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 8) {
            Text("文件任务")
                .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 4)
            if !finishedTasks.isEmpty {
                Button("清除历史") { service.removeFinished() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .help("清除全部已结束的任务记录")
                    .accessibilityLabel("清除任务历史")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            // **W7-3**：空态图标从 `.tertiary` 提到可读次级色 —— `.tertiary` 在浅色下
            // 大约只有 1.6:1，实拍里是一个「几乎看不见的影子」。
            Image(systemName: "tray")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("暂无文件任务")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text("复制、移动、压缩与查重都会出现在这里")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - 进行中

    private func activeRow(_ task: FFTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: Self.icon(for: task.operationKind))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(nsColor: accentStore.color))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.activeSubtitle(task))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if service.canPause(task.id) {
                    rowButton("pause.fill", help: "暂停") { service.pause(task.id) }
                }
                if service.canResume(task.id) {
                    rowButton("play.fill", help: "继续") { service.resume(task.id) }
                }
                if service.canCancel(task.id) {
                    rowButton("xmark", help: "取消") { service.cancel(task.id) }
                }
            }
            ProgressView(value: task.progress)
                .progressViewStyle(.linear)
                .tint(Color(nsColor: accentStore.color))
                .frame(height: 3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func systemRow(_ task: TaskInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "gearshape.2")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.name).font(.system(size: 12)).lineLimit(1)
                Text(task.description.isEmpty ? task.statusDescription : task.description)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text("\(Int(task.progress * 100))%")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    // MARK: - 最近任务

    private func finishedRow(_ task: FFTask) -> some View {
        let expanded = expandedTaskID == task.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: Self.stateIcon(task))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Self.stateColor(task))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title)
                        .font(.system(size: 12))
                        .strikethrough(task.isUndone)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.finishedSubtitle(task))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if service.canUndo(task.id) {
                    rowButton("arrow.uturn.backward", help: "撤销这次\(task.operationKind.title)") {
                        service.undo(task.id)
                    }
                }
                rowButton(expanded ? "chevron.up" : "chevron.down", help: "详情") {
                    expandedTaskID = expanded ? nil : task.id
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            if expanded { detail(task) }
        }
    }

    private func detail(_ task: FFTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let source = task.sourcePath {
                detailLine("源", value: source, path: source)
            }
            if let location = task.locationPath {
                detailLine("目标", value: location, path: location)
            }
            if let elapsed = task.elapsedText {
                detailLine("耗时", value: elapsed, path: nil)
            }
            if task.totalBytes > 0 {
                detailLine("规模", value: Self.byteText(task.totalBytes), path: nil)
            }
            if !task.items.isEmpty {
                Text("条目")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(task.items.prefix(5).enumerated()), id: \.offset) { _, item in
                    Text(item)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if task.items.count > 5 {
                    Text("另有 \(task.items.count - 5) 项…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            if let error = task.errorDetail ?? Self.failureReason(task) {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(nsColor: FFTaskRingButton.failureColorNS))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .padding(.leading, 24)
    }

    private func detailLine(_ label: String, value: String, path: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(path == nil ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.head)
                .help(value)
            if let path {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
                .accessibilityLabel("在访达中显示\(label)")
            }
        }
    }

    // MARK: - 小组件

    private func rowButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - 文案

    static func icon(for kind: FFTaskOperationKind) -> String {
        switch kind {
        case .copy: return "doc.on.doc"
        case .move: return "arrow.right.doc.on.clipboard"
        case .trash: return "trash"
        case .archive: return "archivebox"
        case .other: return "square.stack.3d.up"
        }
    }

    static func activeSubtitle(_ task: FFTask) -> String {
        let count = max(1, task.items.count)
        let percent = Int(task.progress * 100)
        if task.totalBytes > 0 {
            return "\(Self.byteText(task.completedBytes)) / \(Self.byteText(task.totalBytes)) · \(percent)%"
        }
        return "\(count) 个项目 · \(percent)%"
    }

    static func finishedSubtitle(_ task: FFTask) -> String {
        var parts: [String] = [task.operationKind.title]
        if task.isUndone { parts.append("已撤销") }
        if let elapsed = task.elapsedText { parts.append(elapsed) }
        if task.totalBytes > 0 { parts.append(Self.byteText(task.totalBytes)) }
        if parts.count == 1, let finished = task.finishedAt {
            parts.append(Self.relativeText(finished))
        }
        return parts.joined(separator: " · ")
    }

    static func stateIcon(_ task: FFTask) -> String {
        if task.isUndone { return "arrow.uturn.backward.circle" }
        switch task.state {
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .cancelled: return "slash.circle"
        case .paused: return "pause.circle"
        case .queued, .running: return "circle.dotted"
        }
    }

    static func stateColor(_ task: FFTask) -> Color {
        if task.isUndone { return .secondary }
        switch task.state {
        case .finished: return Color(nsColor: FFTaskRingButton.successColorNS)
        case .failed: return Color(nsColor: FFTaskRingButton.failureColorNS)
        case .cancelled, .paused, .queued, .running: return .secondary
        }
    }

    static func failureReason(_ task: FFTask) -> String? {
        if case .failed(let reason) = task.state { return reason }
        return nil
    }

    /// 复用共享 ByteCountFormatter，避免面板里再养一个实例。
    static func byteText(_ bytes: Int64) -> String {
        FFFormat.fileSize(UInt64(max(0, bytes)))
    }

    static func relativeText(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
