import SwiftUI
import AppKit

/// E05（2026-11-27）· 批量重命名的**纯数据层**：规则、预览、冲突判定全部在这里，可单测。
///
/// 为什么与视图分开：冲突判定（同目录互撞 / 撞已存在文件 / 扩展名被改写）是这套弹窗
/// 唯一会毁数据的地方，必须能在毫秒级钉死；SwiftUI 只负责把它画成红绿两列。
enum FFBatchRenameMode: String, CaseIterable, Equatable {
    case pattern = "模式替换"
    case sequence = "编号"
    case caseChange = "大小写"
}

enum FFBatchRenameCaseOption: String, CaseIterable, Equatable {
    case upper = "大写"
    case lower = "小写"
    case capitalized = "首字母大写"
    case unchanged = "不变"

    func apply(_ text: String) -> String {
        switch self {
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .capitalized: return text.capitalized
        case .unchanged: return text
        }
    }
}

/// 一行预览。
struct FFBatchRenamePreviewRow: Identifiable, Equatable {
    let id: String
    let oldName: String
    let newName: String
    /// 冲突原因；nil = 可执行。
    let conflict: String?
    /// 扩展名改写提示（只提示、不拦）。
    let extensionWarning: String?

    var isConflict: Bool { conflict != nil }
    var isChanged: Bool { oldName != newName && !newName.isEmpty }
}

/// 弹窗的完整草稿状态（值类型：改一个字段就整份换掉，SwiftUI 天然重绘）。
struct FFBatchRenameDraft: Equatable {
    var mode: FFBatchRenameMode = .pattern
    var pattern: String = "{name}"
    var prefix: String = ""
    var suffix: String = ""
    var startIndex: Int = 1
    var step: Int = 1
    var caseOption: FFBatchRenameCaseOption = .unchanged

    /// 占位符说明（顶部提示条逐字取自旧窗口，用户不必重新学）。
    static let patternHint = "{name} 原名 · {ext} 扩展名 · {index} 序号 · {index0} 从 0 · {index:3} 补零三位"

    /// 按当前草稿算出的新文件名（未做冲突判定）。
    func newName(for entry: FileEntry, index: Int) -> String {
        switch mode {
        case .pattern:
            return FFBatchRenamePattern.apply(pattern, entry: entry, index: index)
        case .sequence:
            // 保留原扩展名大小写：fileExtension 已 lowercased，会破坏 .JPG。
            let ns = entry.name as NSString
            let ext = ns.pathExtension
            let number = startIndex + index * step
            return prefix + String(number) + suffix + (ext.isEmpty ? "" : "." + ext)
        case .caseChange:
            let ns = entry.name as NSString
            let stem = ns.deletingPathExtension
            let ext = ns.pathExtension
            let cased = caseOption.apply(stem)
            return ext.isEmpty ? cased : cased + "." + ext
        }
    }

    /// 生成整份预览：先算名字，再判冲突（同目录互撞 / 撞已存在文件 / 空名），最后给扩展名提示。
    ///
    /// - Parameter existingNames: 目录 → 该目录里**已存在**的文件名集合（不含被重命名的原名）。
    func preview(entries: [FileEntry],
                 existingNames: [String: Set<String>]) -> [FFBatchRenamePreviewRow] {
        let names = entries.indices.map { newName(for: entries[$0], index: $0) }
        func directory(_ entry: FileEntry) -> String {
            (entry.path as NSString).deletingLastPathComponent
        }
        let groups = Dictionary(grouping: entries.indices) {
            (directory(entries[$0]) as NSString).appendingPathComponent(names[$0]).lowercased()
        }
        return entries.indices.map { i in
            let entry = entries[i]
            let newName = names[i]
            var conflict: String?
            if newName.isEmpty {
                conflict = "新名称为空"
            } else {
                let dir = directory(entry)
                let key = (dir as NSString).appendingPathComponent(newName).lowercased()
                let rivals = groups[key] ?? []
                if newName.contains("/") || newName.contains("\0") || [".",".."].contains(newName) {
                    conflict = "无效文件名"
                } else if rivals.count > 1 {
                    let involved = rivals.prefix(4).map { entries[$0].name }.sorted()
                    conflict = "与「" + involved.joined(separator: "」「") + "」改成了同一个名字：" + newName
                } else if newName != entry.name && (existingNames[dir] ?? []).contains(newName) {
                    conflict = "目录里已有「" + newName + "」"
                }
            }
            let oldExt = (entry.name as NSString).pathExtension
            let newExt = (newName as NSString).pathExtension
            var warning: String?
            if oldExt != newExt {
                if oldExt.isEmpty { warning = "将新增扩展名：" + newExt }
                else if newExt.isEmpty { warning = "将去掉扩展名：" + oldExt }
                else { warning = "扩展名将从 " + oldExt + " 变为 " + newExt }
            }
            return FFBatchRenamePreviewRow(id: entry.path,
                                           oldName: entry.name,
                                           newName: newName,
                                           conflict: conflict,
                                           extensionWarning: warning)
        }
    }

    /// 是否允许执行：无任何冲突、且至少一行真的改名。
    static func canRename(_ rows: [FFBatchRenamePreviewRow]) -> Bool {
        !rows.isEmpty && rows.allSatisfy { !$0.isConflict } && rows.contains { $0.isChanged }
    }

    /// 底部图例：把「有没有冲突」这句结论说出来（旧窗口 R4-12 的硬要求）。
    static func legend(_ rows: [FFBatchRenamePreviewRow]) -> String {
        let conflicts = rows.filter { $0.isConflict }.count
        return conflicts == 0
            ? "无冲突  橙字 = 扩展名将被改写"
            : "\(conflicts) 处冲突（红字，悬停看原因）  橙字 = 扩展名将被改写"
    }
}

/// E05 · 批量重命名 Sheet（16pt 圆角玻璃 + 顶部规则条 + 中部红绿 Diff + 底部胶囊确认）。
///
/// 入口仍是 `BatchRenameWindowController`（菜单 / 快捷键 / 底坞共用同一个 shared），
/// 这里只是把它的**内容**换成 SwiftUI —— 外壳窗口、撤销注册、CoreBridge 调用全部不动。
struct FFBatchRenameSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Binding var draft: FFBatchRenameDraft
    var rows: [FFBatchRenamePreviewRow]
    /// 「只看冲突」筛选开关。
    @Binding var onlyConflicts: Bool
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}

    private var visibleRows: [FFBatchRenamePreviewRow] {
        onlyConflicts ? rows.filter { $0.isConflict } : rows
    }
    private var canRename: Bool { FFBatchRenameDraft.canRename(rows) }
    private var accent: Color { Color(nsColor: accentStore.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ruleBar
            hintRow
            diffHeader
            diffList
            footer
        }
        .padding(18)
        .frame(minWidth: 620, minHeight: 430)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        )
    }

    // MARK: - 顶部规则条

    private var ruleBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $draft.mode) {
                ForEach(FFBatchRenameMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch draft.mode {
            case .pattern:
                HStack(spacing: 8) {
                    Text("查找/替换")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("{name}", text: $draft.pattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
            case .sequence:
                HStack(spacing: 8) {
                    labeledField("前缀", text: $draft.prefix)
                    labeledField("后缀", text: $draft.suffix)
                    labeledStepper("起始", value: $draft.startIndex)
                    labeledStepper("步长", value: $draft.step)
                }
            case .caseChange:
                HStack(spacing: 8) {
                    Picker("大小写", selection: $draft.caseOption) {
                        ForEach(FFBatchRenameCaseOption.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }
    }

    private func labeledField(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
        }
    }

    private func labeledStepper(_ title: String, value: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
        }
    }

    private var hintRow: some View {
        Text(FFBatchRenameDraft.patternHint)
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    // MARK: - 中部 Diff

    private var diffHeader: some View {
        HStack(spacing: 10) {
            Text("原名")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 220, alignment: .leading)
            Text("新名")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle("只看冲突", isOn: $onlyConflicts)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
        }
    }

    private var diffList: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(visibleRows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 10) {
                        Text(row.oldName)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 220, alignment: .leading)
                        Text(row.newName.isEmpty ? "（空）" : row.newName)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(row.isConflict ? Color.red : (row.extensionWarning != nil
                                ? Color.orange : Color.primary))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(row.conflict ?? row.extensionWarning ?? "")
                        Spacer(minLength: 8)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(index % 2 == 0 ? Color.primary.opacity(0.03) : Color.clear)
                }
                if visibleRows.isEmpty {
                    Text("没有需要显示的行")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 10) {
            Text(FFBatchRenameDraft.legend(rows))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("取消", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("重命名", action: onConfirm)
                .keyboardShortcut(.defaultAction)
                .disabled(!canRename)
                .buttonStyle(.borderedProminent)
                .tint(accent)
        }
    }
}
