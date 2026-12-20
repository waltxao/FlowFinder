import SwiftUI
import AppKit

/// E05（2026-11-27）· 快捷整理 Sheet 的纯数据层：预设分段、路由提示、Diff 行投影。
///
/// 真源仍是 `FFQuickOrganizeAction` / `FFQuickOrganizeRouter` / `FFOrganizePlanDiff`；
/// 这里只做「把执行计划翻译成一行行可读文本 + 给出路由结论」的可单测投影。
enum FFQuickOrganizeOutcome: Equatable {
    /// 本地规则算出、0 Token。
    case local
    /// 语义动作走本地 AI。
    case localAI
    /// 语义动作走第三方 API。
    case thirdParty
    /// 语义动作但 AI 不可用（本地未就绪 / 未填 Key）—— 只提示，不假装算过。
    case aiUnavailable(String)

    var banner: String {
        switch self {
        case .local: return "本地规则 · 0 Token · 立即在设备上完成"
        case .localAI: return "本地 AI 语义整理 · 数据不出本机"
        case .thirdParty: return "第三方 AI · 只发送文件名与类型，不发送文件内容"
        case .aiUnavailable(let why): return "需要 AI 才能完成：" + why
        }
    }

    var isBlocked: Bool {
        if case .aiUnavailable = self { return true }
        return false
    }
}

/// 预览一行（与 `FFPlanOperationItem` 同构，但只留展示需要的字段）。
struct FFQuickOrganizeRow: Identifiable, Equatable {
    let id: String
    let source: String
    let target: String
    let operation: String
    let note: String
}

struct FFQuickOrganizePreview: Equatable {
    var action: FFQuickOrganizeAction
    var outcome: FFQuickOrganizeOutcome
    var rows: [FFQuickOrganizeRow]
    var skipped: [String]

    var summary: String {
        if rows.isEmpty && skipped.isEmpty { return "没有需要整理的文件" }
        var text = String(rows.count) + " 项操作"
        if !skipped.isEmpty { text += " · " + String(skipped.count) + " 项重名跳过" }
        return text
    }

    var canExecute: Bool { !outcome.isBlocked && !rows.isEmpty }

    /// 由真实 Plan-Diff 投影（引擎 → 结论，items → 行，skipped → 跳过清单）。
    static func make(action: FFQuickOrganizeAction,
                     diff: FFOrganizePlanDiff,
                     aiUnavailableReason: String? = nil) -> FFQuickOrganizePreview {
        let outcome: FFQuickOrganizeOutcome
        switch diff.engine {
        case .localRule: outcome = .local
        case .localAI: outcome = .localAI
        case .thirdPartyAPI: outcome = .thirdParty
        }
        let rows = diff.items.map { item -> FFQuickOrganizeRow in
            // 移动类操作的「目标」应该是**目标文件夹名**（用户关心归到哪个目录），
            // 而 item.displayTarget 给的是目标路径最后一段（重命名时才有意义）。
            let target: String
            if item.operation == .move {
                let parent = (item.targetPath as NSString).deletingLastPathComponent
                target = parent.isEmpty ? item.displayTarget : (parent as NSString).lastPathComponent
            } else {
                target = item.displayTarget
            }
            return FFQuickOrganizeRow(id: item.sourcePath + "->" + item.targetPath,
                                    source: item.displayName,
                                    target: target,
                                    operation: item.operationTitle,
                                    note: item.note)
        }
        let skipped = diff.skipped.map(\.fileName)
        if let reason = aiUnavailableReason, !reason.isEmpty {
            return FFQuickOrganizePreview(action: action,
                                          outcome: .aiUnavailable(reason),
                                          rows: rows,
                                          skipped: skipped)
        }
        return FFQuickOrganizePreview(action: action, outcome: outcome, rows: rows, skipped: skipped)
    }
}

/// E05 · 快捷整理 Sheet（顶部 5 枚预设分段胶囊 + 路由提示条 + Diff 预览 + 确认执行）。
struct FFQuickOrganizeSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    var preview: FFQuickOrganizePreview
    /// 当前选中的预设（顶部胶囊）。
    @Binding var selectedAction: FFQuickOrganizeAction
    /// 用户点另一枚胶囊时回调（由外壳重算 preview）。
    var onSelectAction: (FFQuickOrganizeAction) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}

    private var accent: Color { Color(nsColor: accentStore.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            actionBar
            banner
            diffList
            footer
        }
        .padding(18)
        .frame(minWidth: 620, minHeight: 420)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
    }

    private var actionBar: some View {
        HStack(spacing: 6) {
            ForEach(FFQuickOrganizeCatalog.rules) { rule in
                Button {
                    selectedAction = rule.action
                    onSelectAction(rule.action)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: rule.isAI ? "sparkles" : "bolt.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(rule.title)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(
                        Capsule().fill(selectedAction == rule.action
                                      ? accent.opacity(0.18) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule().strokeBorder(selectedAction == rule.action
                                              ? accent.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private var banner: some View {
        HStack(spacing: 6) {
            Image(systemName: preview.outcome.isBlocked ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(preview.outcome.isBlocked ? Color.orange : Color.secondary)
            Text(preview.outcome.banner)
                .font(.system(size: 11))
                .foregroundStyle(preview.outcome.isBlocked ? Color.orange : Color.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(preview.summary)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var diffList: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(preview.rows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 10) {
                        Text(row.source)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 240, alignment: .leading)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(row.target)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(row.operation)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(index % 2 == 0 ? Color.primary.opacity(0.03) : Color.clear)
                }
                ForEach(preview.skipped, id: \.self) { name in
                    HStack(spacing: 8) {
                        Text(name)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text("重名跳过")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.orange)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("执行后可 ⌘Z 一次撤销整批")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("取消", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("确认执行", action: onConfirm)
                .keyboardShortcut(.defaultAction)
                .disabled(!preview.canExecute)
                .buttonStyle(.borderedProminent)
                .tint(accent)
        }
    }
}

// MARK: - 弹出壳（FFGlassSheetHost + NSHostingView）

/// E05 · 快捷整理的 SwiftUI 弹出壳。
///
/// 为什么要继承玻璃面板基类而不是自己造窗口：sheet 的圆角、遮罩、Esc 取消、
/// 与主窗的模态绑定都在基类里，重写一遍只会多一套会漂移的几何。
/// 这里只负责把 SwiftUI 内容塞进 body，并在切换预设时重算 preview。
final class FFQuickOrganizeSheet: FFGlassSheetHost {

    var onExecute: ((FFOrganizePlanDiff, String) -> Void)?

    private let directory: String
    private var diff: FFOrganizePlanDiff
    private var revision = 0
    private var planning: Task<Void, Never>?
    private var submitted = false
    private var action: FFQuickOrganizeAction
    private var preview: FFQuickOrganizePreview
    /// Plan 10C-R3 · D1：宿主类型固定为「读盒子的视图」，只在 installContent 建一次。
    private var host: NSHostingView<FFHostingBoxView<FFQuickOrganizeSwiftUIView>>?
    /// 预览内容的持久盒（`switchAction` 重算后只写这里）。
    private let box = FFHostingContentBox<FFQuickOrganizeSwiftUIView>(FFQuickOrganizeSwiftUIView(
        preview: FFQuickOrganizePreview(action: .byFileType, outcome: .local, rows: [], skipped: []),
        selectedAction: .constant(.byFileType),
        onSelectAction: { _ in },
        onCancel: {},
        onConfirm: {}))
    private var selectedActionState: FFQuickOrganizeAction

    /// 重算计划的闭包：由 MainWindowController 注入（复用 `FFQuickOrganizeRouter`）。
    var replan: ((FFQuickOrganizeAction) async throws -> FFOrganizePlanDiff)?

    init(directory: String,
         action: FFQuickOrganizeAction,
         preview: FFQuickOrganizePreview,
         diff: FFOrganizePlanDiff) {
        self.directory = directory
        self.action = action
        self.selectedActionState = action
        self.preview = preview
        self.diff = diff
        let body = NSView()
        let box = FFClosureBox()
        super.init(title: "快捷整理 — " + (directory as NSString).lastPathComponent,
                   bodyView: body,
                   primaryButton: (title: "确认执行", isDestructive: false),
                   secondaryButton: "取消",
                   primaryAction: { box.closure?() })
        box.closure = { [weak self] in self?.execute() }
        installContent(in: body)
    }

    required init?(coder: NSCoder) {
        fatalError("FFQuickOrganizeSheet 不支持 IB 初始化")
    }

    private func installContent(in body: NSView) {
        // Plan 10C-R3 · D1：唯一一次构造根视图；之后刷新只写 box.content。
        box.content = makeView()
        let hosting = NSHostingView(rootView: FFHostingBoxView(box: box))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        body.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: body.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            hosting.widthAnchor.constraint(equalToConstant: 640),
            hosting.heightAnchor.constraint(equalToConstant: 420),
        ])
        host = hosting
    }

    private func makeView() -> FFQuickOrganizeSwiftUIView {
        FFQuickOrganizeSwiftUIView(
            preview: preview,
            selectedAction: Binding(
                get: { [weak self] in self?.selectedActionState ?? .byFileType },
                set: { [weak self] value in self?.selectedActionState = value }
            ),
            onSelectAction: { [weak self] next in self?.switchAction(to: next) },
            onCancel: { [weak self] in self?.planning?.cancel(); self?.close() },
            onConfirm: { [weak self] in self?.execute() }
        )
    }

    /// 换预设：重跑路由器（本地规则同步返回，语义动作走 AI），拿新计划再刷新。
    func switchAction(to next: FFQuickOrganizeAction) {
        guard !submitted else { return }
        revision += 1
        let request = revision
        planning?.cancel()
        selectedActionState = next
        action = next
        preview = FFQuickOrganizePreview(action: next, outcome: .local, rows: [], skipped: [])
        box.content = makeView()
        guard let replan else { return }
        planning = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let newDiff = try await replan(next)
                guard !Task.isCancelled, request == revision else { return }
                self.diff = newDiff
                self.preview = FFQuickOrganizePreview.make(action: next, diff: newDiff)
            } catch {
                guard !Task.isCancelled, request == revision else { return }
                self.preview = FFQuickOrganizePreview(
                    action: next,
                    outcome: .aiUnavailable(error.localizedDescription),
                    rows: [],
                    skipped: []);
            }
            // Plan 10C-R3 · D1：重算完只写盒子（旧实现在这里重灌整棵 rootView）。
            self.box.content = self.makeView()
        }
    }

    func execute() {
        guard !submitted, preview.canExecute, preview.action == selectedActionState,
              preview.action == action else { return }
        submitted = true
        revision += 1
        planning?.cancel()
        let plan = diff
        close()
        onExecute?(plan, directory)
    }
}
