import SwiftUI
import AppKit

/// C5：任务对象路径存在性由模型后台预计算，SwiftUI body 不再同步触盘。
@MainActor
final class FFTaskLocationAvailabilityModel: ObservableObject {
    @Published private(set) var existingPaths: Set<String> = []
    private var generation = 0

    func refresh(paths: [String]) {
        let unique = Set(paths)
        guard !unique.isEmpty else {
            existingPaths = []
            return
        }
        generation += 1
        let current = generation
        Task.detached(priority: .utility) {
            let existing = Set(unique.filter { FileManager.default.fileExists(atPath: $0) })
            await MainActor.run { [weak self] in
                guard let self, self.generation == current else { return }
                self.existingPaths = existing
            }
        }
    }

    func contains(_ path: String) -> Bool {
        existingPaths.contains(path)
    }
}

/// R08d（2026-12-03，Plan 05）· 方案 10A：任务中心卡片的液态玻璃工作台。
///
/// 旧实现把 `TaskPanelWindowController` 的 AppKit 四列表格借给卡片，灰底 + 等宽排布，
/// 与卡片体系其它九张完全不是一个语言。这里按 10A 重画：
/// · 顶部玻璃分段（全部 / 进行中 / 已完成 / 失败）+ 玻璃胶囊组（刷新 / 清除已完成）
/// · 进行中子卡：类型彩色徽标 + 进度条 + 取消 / 暂停圆钮
/// · 历史子卡：完成 / 失败 / 已撤销 + 定位 + 撤销，点击行展开源与目标路径
/// · 空态：精致玻璃图标徽标 + 一句引导
///
/// 双数据源保持不变（`FFTaskService.shared.$tasks` + `TaskSchedulerManager.shared.$allTasks`），
/// 老 `TaskPanelWindowController` 一律不删（⌘0 独立窗仍走它，有既有单测）。
struct FFTaskCenterCardSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 四段筛选。
    enum Stage: String, CaseIterable, Identifiable {
        case all, active, done, failed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .active: return "进行中"
            case .done: return "已完成"
            case .failed: return "失败"
            }
        }
    }

    /// 统一行模型：把两套任务系统的差异收在这里，列表只认它。
    struct Row: Identifiable {
        enum Origin { case app(FFTask), system(TaskInfo) }
        let id: String
        let title: String
        let summary: String
        let isActive: Bool
        let isFailed: Bool
        let isUndone: Bool
        let progress: Double
        let locationPath: String?
        let sourcePath: String?
        let targetPath: String?
        let items: [String]
        let origin: Origin
        let startedAt: Date
    }

    /// 定位出口（宿主转发到 `revealTaskLocation(path:)`）。
    var onReveal: ((String) -> Void)?

    @State private var stage: Stage = .all
    @State private var expandedRowID: String?
    @State private var cancelling: Set<String> = []
    @State private var cancelErrors: Set<String> = []
    @ObservedObject private var service = FFTaskService.shared
    @ObservedObject private var scheduler = TaskSchedulerManager.shared
    @StateObject private var locationAvailability = FFTaskLocationAvailabilityModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            if rows.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if !activeRows.isEmpty {
                            sectionCard("进行中", rows: activeRows, accent: Color(nsColor: accentStore.color))
                        }
                        if !historyRows.isEmpty {
                            sectionCard("历史记录", rows: historyRows, accent: Color.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { TaskSchedulerManager.shared.refreshTasks() }
        .task(id: locationPaths) {
            locationAvailability.refresh(paths: locationPaths)
        }
    }

    private var locationPaths: [String] {
        rows.compactMap(\.locationPath)
    }

    // MARK: - 顶部工具条

    private var toolbar: some View {
        HStack(spacing: 10) {
            FFCardGlassSegmentedControl(items: Stage.allCases,
                                        title: { $0.title },
                                        selection: $stage)
            Spacer(minLength: 8)
            Button {
                TaskSchedulerManager.shared.refreshTasks()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(FFGlassTone.interactive(), in: .circle)
            .help("刷新任务列表")
            .accessibilityIdentifier("taskCenter.action.refresh")
            Button {
                service.removeFinished()
                scheduler.clearCompletedTasks()
            } label: {
                Text("清除已完成")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .frame(height: 24)
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
            .disabled(!allRows.contains { !$0.isActive && !$0.isFailed })
            .help("清除全部已完成与已取消的记录，保留失败记录")
            .accessibilityIdentifier("taskCenter.action.clear")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - 分区子卡

    private func sectionCard(_ title: String, rows: [Row], accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(accent).frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(rows.count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 1) {
                ForEach(rows) { row in
                    rowView(row)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        )
    }

    // MARK: - 单行

    private func rowView(_ row: Row) -> some View {
        let expanded = expandedRowID == row.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                statusGlyph(row)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(row.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if row.isUndone {
                            Text("已撤销")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                    }
                    Text(row.summary)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if row.isActive {
                    Text("\(Int(row.progress * 100))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    if cancelling.contains(row.id) {
                        Text("正在取消…").font(.caption)
                    } else if canCancel(row) {
                        if cancelErrors.contains(row.id) { Text("取消失败，请重试").font(.caption) }
                        actionButton("stop.circle", tooltip: "取消任务") { cancel(row) }
                    } else {
                        Text("不可中断").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    if let path = row.locationPath, locationAvailability.contains(path) {
                        actionButton("scope", tooltip: "定位到该任务的对象") { onReveal?(path) }
                    }
                    if canUndo(row) {
                        actionButton("arrow.uturn.backward", tooltip: "撤销这次操作") { undo(row) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.14)) {
                    expandedRowID = expanded ? nil : row.id
                }
            }
            if row.isActive {
                // 连续圆角进度条：与卡片其它进度语言一致（不用系统 `ProgressView` 细线）。
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(Color(nsColor: accentStore.color))
                            .frame(width: max(2, geo.size.width * row.progress))
                    }
                }
                .frame(height: 3)
                .padding(.top, 4)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    if let source = row.sourcePath { detailLine("源", source) }
                    if let target = row.targetPath { detailLine("目标", target) }
                    ForEach(Array(row.items.prefix(5).enumerated()), id: \.offset) { _, item in
                        detailLine("条目", item)
                    }
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 5)
        .opacity(row.isUndone ? 0.55 : 1)
    }

    @ViewBuilder
    private func statusGlyph(_ row: Row) -> some View {
        let (symbol, tint): (String, Color) = {
            if row.isUndone { return ("arrow.uturn.backward.circle", .secondary) }
            if row.isFailed { return ("exclamationmark.circle.fill", .red) }
            if row.isActive { return ("arrow.triangle.2.circlepath", Color(nsColor: accentStore.color)) }
            return ("checkmark.circle.fill", Color(nsColor: FFDesign.Color.srgb(0.13, 0.65, 0.35, alpha: 1)))
        }()
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 16)
    }

    private func actionButton(_ symbol: String, tooltip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Color.primary.opacity(0.045)))
            Text(allRows.isEmpty ? "暂无后台任务" : "当前筛选无匹配任务")
                .font(.system(size: 13, weight: .semibold))
            if !allRows.isEmpty { Button("查看全部任务") { stage = .all } }
            Text(allRows.isEmpty ? "复制、移动、查重或同步任务会在此实时显示" : "可以切换到其他分类")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - 数据折算

    private var allRows: [Row] {
        let appRows = service.tasks.map { task -> Row in
            Row(id: task.id,
                title: task.title,
                summary: task.detail.isEmpty ? task.statusText : "\(task.statusText) · \(task.detail)",
                isActive: task.isActive,
                isFailed: { if case .failed = task.state { return true }; return false }(),
                isUndone: task.isUndone,
                progress: task.progress,
                locationPath: task.locationPath,
                sourcePath: task.sourcePath,
                targetPath: task.locationPath,
                items: task.items,
                origin: .app(task),
                startedAt: task.startedAt)
        }
        let systemRows = scheduler.allTasks.map { info -> Row in
            Row(id: info.id,
                title: info.name,
                summary: info.description.isEmpty ? Self.systemStatusText(info.status) : "\(Self.systemStatusText(info.status)) · \(info.description)",
                isActive: info.isActive,
                isFailed: info.status == .failed,
                isUndone: false,
                progress: info.progress,
                locationPath: nil,
                sourcePath: nil,
                targetPath: nil,
                items: [],
                origin: .system(info),
                startedAt: info.createdAt)
        }
        return appRows + systemRows
    }

    private var rows: [Row] {
        let base = allRows
        switch stage {
        case .all: return base
        case .active: return base.filter(\.isActive)
        case .done: return base.filter { !$0.isActive && !$0.isFailed }
        case .failed: return base.filter(\.isFailed)
        }
    }

    /// `TaskInfo` 没有 `statusText`，在这里把状态枚举翻成中文（不动 Model 层，避免连带既有断言）。
    static func systemStatusText(_ status: TaskInfo.TaskStatus) -> String {
        switch status {
        case .pending: return "等待中"
        case .running: return "进行中"
        case .completed: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private var activeRows: [Row] { rows.filter(\.isActive) }
    private var historyRows: [Row] { rows.filter { !$0.isActive } }

    // MARK: - 动作

    private func canCancel(_ row: Row) -> Bool {
        switch row.origin {
        case .app(let task): return service.canCancel(task.id)
        case .system(let info): return scheduler.allTasks.contains { $0.id == info.id && $0.isActive }
        }
    }

    private func cancel(_ row: Row) {
        guard canCancel(row), cancelling.insert(row.id).inserted else { return }
        cancelErrors.remove(row.id)
        DispatchQueue.main.async {
            defer { cancelling.remove(row.id) }
            guard canCancel(row) else { return }
            switch row.origin {
            case .app(let task): service.cancel(task.id)
            case .system(let info):
                if !scheduler.cancelTask(taskId: info.id) { cancelErrors.insert(row.id) }
            }
        }
    }

    private func canUndo(_ row: Row) -> Bool {
        guard case .app(let task) = row.origin else { return false }
        return !task.isActive && !task.isUndone && FFTaskService.shared.canUndo(task.id)
    }

    private func undo(_ row: Row) {
        guard case .app(let task) = row.origin else { return }
        FFTaskService.shared.undo(task.id)
    }
}
