import AppKit

/// NSScrollView 的文档视图用翻转坐标，内容比可视区短时贴顶而不是贴底。
/// 非翻转的 NSStackView 直接作 documentView 时，macOS 会把短内容压在底部。
///
/// Wave 1 迁移：本类型原先声明在 `ExpandableDetailsBar.swift` 顶部。那 6 个文件
/// 已按执行单物理删除（卡片内 3 份旧壳 + 双宿主黑客），但本类型是**通用基础设施**、
/// 与底坞毫无关系 —— 设置页 AI 分区、总览浮层、查重卡、SMB 面板、搜索过滤侧栏、
/// 文本编辑卡都在复用同一个实现。因此随旧壳一起消失是错的，独立成文件保住唯一真源，
/// 绝不允许多写第二份（各写一份的口径漂移正是本仓踩过的坑）。
final class FFFlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}