import SwiftUI
import AppKit

/// Wave 4A · W4A-1.1：弹窗作用域。
///
/// 这是 Plan 10D 的核心铁律在类型层的落点：
/// **只影响单张卡片的弹窗必须只在那张卡里出现** —— 对侧卡片与侧栏保持 100% 清晰。
/// 用枚举而不是「一个 bool + 一个可选 UUID」，是因为后者能表达出
/// 「`isCardScoped == true` 但 `cardID == nil`」这种没有意义的状态，
/// 而每一种无意义状态迟早会在某个分支里被误解。
enum FFGlassDialogScope: Equatable {
    /// 单卡作用域：Scrim 只覆盖目标卡片 16pt 圆角内，弹体居中于该卡。
    case card(UUID)
    /// 主窗作用域：覆盖主窗内容区居中。
    case window

    /// 卡片 id（窗口级为 nil）。
    var cardID: UUID? {
        if case .card(let id) = self { return id }
        return nil
    }
}

/// L1 弹窗按钮的角色。
enum FFGlassDialogButtonRole {
    case primary
    case destructive
    case secondary
}

/// L1 弹窗按钮。
struct FFGlassDialogButton: Identifiable {
    let id = UUID()
    let title: String
    let role: FFGlassDialogButtonRole
    /// `Return` 是主按钮、`Escape` 是取消 —— 由调用方显式指定，不靠猜。
    let keyboardShortcut: KeyEquivalent?
    let keyboardShortcutModifiers: EventModifiers
    let action: () -> Void

    init(title: String,
         role: FFGlassDialogButtonRole = .secondary,
         keyboardShortcut: KeyEquivalent? = nil,
         keyboardShortcutModifiers: EventModifiers = [],
         action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.keyboardShortcut = keyboardShortcut
        self.keyboardShortcutModifiers = keyboardShortcutModifiers
        self.action = action
    }

    static func primary(_ title: String, action: @escaping () -> Void) -> FFGlassDialogButton {
        FFGlassDialogButton(title: title, role: .primary,
                            keyboardShortcut: .return, action: action)
    }
    static func destructive(_ title: String, action: @escaping () -> Void) -> FFGlassDialogButton {
        FFGlassDialogButton(title: title, role: .destructive, action: action)
    }
    static func cancel(_ title: String = "取消", action: @escaping () -> Void = {}) -> FFGlassDialogButton {
        FFGlassDialogButton(title: title, role: .secondary,
                            keyboardShortcut: .escape, action: action)
    }
}

/// 输入井的可变草稿（`@Observable`，让 SwiftUI 输入框与回调读到同一份值）。
///
/// 为什么需要它：`FFGlassDialogWell.text` 要一个 `Binding<String>`，
/// 而弹窗模型是**值类型**、由呈现器按值保存。直接用 `@State` 拿不到回调里的最新输入，
/// 用一个引用类型的草稿盒，视图与回调就共享同一份可变状态。
/// 刻意**不加** `@MainActor`：它只是一个可变文本盒，构造与读写在任何线程都成立。
/// 加上去会把所有调用方（含 AppKit 事件回调）拖进隔离链，收益为零。
final class FFGlassDialogDraft: ObservableObject {
    @Published var text: String = ""

    init(_ text: String = "") { self.text = text }

    var textBinding: Binding<String> {
        Binding(get: { self.text }, set: { self.text = $0 })
    }
}

/// 复选框草稿（与 `FFGlassSelectionDraft` 同一思路）。
final class FFGlassToggleDraft: ObservableObject {
    @Published var value: Bool

    init(_ value: Bool = false) { self.value = value }

    var binding: Binding<Bool> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }
}

/// 标签颜色草稿（`TagColor` 是 `Int` 枚举，不能复用文本草稿）。
final class FFGlassTagColorDraft: ObservableObject {
    @Published var value: TagColor

    init(_ value: TagColor = .none) { self.value = value }

    var binding: Binding<TagColor> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }
}

/// 单选列表的选中项草稿（与 `FFGlassDialogDraft` 同一思路：值型弹窗模型需要引用型状态盒）。
///
/// 为什么不加 `@MainActor`：与 `FFGlassDialogDraft` 一致 —— 它只是装一个 Int，
/// 加隔离会把所有调用方（含 AppKit 事件回调）拖进隔离链，收益为零。
final class FFGlassSelectionDraft: ObservableObject {
    @Published var index: Int = 0

    init(_ index: Int = 0) { self.index = index }

    var indexBinding: Binding<Int> {
        Binding(get: { self.index }, set: { self.index = $0 })
    }
}

/// 内凹微实井的内容形态。
enum FFGlassDialogWell {
    case text(Binding<String>, placeholder: String)
    /// 只读列表（用于「查看详情」这类纯展示）。
    case list([String])
    case checkbox(Binding<Bool>, label: String)
    case suffixChips([String], onPick: (String) -> Void)
    /// **颜色选择行**（Wave 4C · W4C-3）：Finder 7 色 + 无色，点选写入绑定。
    case colorRow(colors: [TagColor], selected: Binding<TagColor>)
    /// **可单选列表**（Wave 4B · W4B-0.6）。
    ///
    /// 用于「合并到哪个标签」这类必须让用户挑选的场景。旧实现把多目标降级成只读列表
    /// 并强制取第一个，用户根本没法选第 2 个及以后的目标 —— 那是功能缺失而非样式问题。
    case selectableList([String], selectedIndex: Binding<Int>)
}

/// L1 弹窗的完整数据模型。
struct FFGlassDialogModel {
    var title: String
    var message: String?
    /// SF Symbol 名。
    var iconSymbol: String = "questionmark.circle.fill"
    /// 危险操作：徽标走红色晕圈，主按钮走红。
    var isDestructive: Bool = false
    /// 主内凹井（预览列表 / 单字段输入 / 复选框）。
    var well: FFGlassDialogWell?
    /// 井下方的**辅助行**（典型用法：输入框 + 常用后缀快选胶囊）。
    ///
    /// 为什么不合并进 `well`：一个 `enum` 只能表达一种形态，
    /// 而「输入框 + 快选」天然是两件事 —— 硬塞成一个 case 会让每个调用点
    /// 都得自己拼包一层，反而更难读。分开两个字段，渲染顺序固定。
    var accessoryChips: ([String], onPick: (String) -> Void)?
    /// 井下方的**辅助复选框**（典型用法：「不再询问」）。
    var accessoryToggle: (Binding<Bool>, label: String)?
    /// 主井后追加的**第二个井**（Wave 4C · W4C-3）。
    ///
    /// 典型用法：新建标签 = 「名称输入井」+「颜色选择井」。
    /// 一个 `well` 字段只能表达一种形态，而这两者是并列关系，不是主从关系。
    var secondaryWell: FFGlassDialogWell?
    var buttons: [FFGlassDialogButton] = []
    /// 弹体宽度。卡片作用域下由呈现器按 `min(标准宽, cardWidth - 28)` 收窄。
    var width: CGFloat = FFGlassDialogMetrics.modalStandardWidth
    /// 不可关闭（破坏性确认必须显式选一个按钮）。
    var blocksScrimDismiss: Bool = false
}