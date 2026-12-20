import AppKit
import STPluginNeon
import STTextView
import SwiftUI
import TreeSitterResource
import Textual
import WebKit

/// v0.8.1 Task 4.4 · HTML / JSON / Markdown / TXT 卡片式预览与编辑。
///
/// 三条硬规则（PLAN 模块 D，G07 换编辑器后仍然生效）：
/// 1. HTML 预览走 `WKWebView`，**禁 JS + 拦所有外链**（只放行 about:blank 首帧），
///    绝不用开着 JS 的 `loadFileURL` 直接喂本地 HTML；
/// 2. `> 2MB` 只读预览前 512KB，并在卡顶给提示条（字节判定见 `FFTextFilePolicy`）；
/// 3. 保存只走 `FFTextFileWriter.saveAtomically`（`Data.write(.atomic)`），保存后 `isDirty` 复位。
///
/// G07 换栈：源码编辑区从只读 `NSTextView` 换成 `STTextView` + Neon(Tree-sitter) 语法高亮
/// （行号、当前行高亮、Tab/缩进由 STTextView 自身负责），Markdown 增加
/// 「预览 / 源码 / 分屏」三态，预览用 Textual 渲染标题、列表、代码块与表格。
///
/// 击键只更新 dirty 标记，不重建视图——否则光标会跳到文末、中文输入法会断字。
final class FFTextEditorCardView: NSView, WKNavigationDelegate, STTextViewDelegate {

    /// 内容区展示模式（HTML 只有前两态，Markdown 三态全开，其余格式恒为源码）。
    enum ContentMode: String, Equatable {
        case source
        case preview
        case split
    }

    // MARK: - 回调

    /// dirty 状态变化（宿主据此在卡头显示未保存橙点）。
    var onDirtyChanged: ((Bool) -> Void)?
    /// 保存成功 / 失败提示。
    var onStatus: ((String) -> Void)?

    // MARK: - 状态

    private(set) var url: URL?
    private(set) var format: FFTextEditorFormat = .plainText
    private(set) var isDirty = false
    private(set) var isReadonly = false
    private(set) var loadResult: FFTextFilePolicy.LoadResult?
    private(set) var contentMode: ContentMode = .source

    // MARK: - 子视图

    private let noticeBanner = NSTextField(labelWithString: "")
    private let errorBanner = NSTextField(labelWithString: "")
    private let toolbar = NSStackView()
    /// R05：工具条悬浮胶囊底（纯装饰，不参与命中、不参与 autolayout）。
    private let toolbarCapsuleLayer = CALayer()
    private let formatButton = NSButton(title: "格式化", target: nil, action: nil)
    private let saveButton = NSButton(title: "保存", target: nil, action: nil)
    private let dirtyDot = NSView()
    private let dirtyLabel = NSTextField(labelWithString: "未保存")
    /// 卡片身份：文件名 + 格式。真机取证发现原工具栏只有「未保存 / 格式化 / 保存」，
    /// 打开 note.txt 后整块右栏只有内容与保存钮，用户无从判断自己在编辑哪个文件。
    private let nameLabel = NSTextField(labelWithString: "")
    /// 内容区容器：源码 / 预览 / 分屏三种排布都铰在这里。
    private let contentArea = NSView()
    private let editorScroll = NSScrollView()
    private let previewScroll = NSScrollView()
    private let stTextView = STTextView(frame: .zero)
    private var neonPluginID: STPluginIdentifier?
    private var webView: WKWebView?
    private var markdownDocument: NSView?
    /// 上一次渲染进预览区的 Markdown 正文：分屏态每敲一个字都会走到
    /// `renderPreviewIfNeeded()`，无脑重建 `NSHostingView` 会把输入法候选框顶掉，
    /// 故只在正文真的变了才重建。
    private var lastRenderedMarkdown: String?
    /// 程序性灌正文（打开文件 / 格式化 JSON）期间必须屏蔽 `textViewDidChangeText`：
    /// STTextView 在 `text` setter 里也会发文本变更通知，不挡住就会让刚打开的文件
    /// 立刻变成「未保存」。
    private var isApplyingContent = false
    /// T00g（Plan 07）：通知观察 token（随视图销毁自动解绑，防止 selector 泄漏）。
    private var noteTokens: [FFNoteSelectorToken] = []
    /// 「预览 / 源码 / 分屏」切换（非 HTML / Markdown 恒隐藏）。
    private let previewToggle = NSSegmentedControl(labels: ["预览", "源码"], trackingMode: .selectOne, target: nil, action: nil)
    // H06：顶栏补「在外部应用打开」与「关闭 ×」，底部补一条轻量信息条。
    private let openExternallyButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    /// R05：信息胶囊浮在正文右下角之上，必须不参与命中 —— 否则会吃掉最后几行的点击。
    private let infoBar = FFPillPassThroughView()
    private let infoLabel = NSTextField(labelWithString: "")
    /// 关闭卡片回调：宿主（预览工具页）收到后把卡片从容器里摘掉。
    var onRequestClose: (() -> Void)?

    // 三种内容区排布各自一套约束，切换时整组启停。
    private var fullEditorConstraints: [NSLayoutConstraint] = []
    private var fullPreviewConstraints: [NSLayoutConstraint] = []
    private var splitConstraints: [NSLayoutConstraint] = []

    // MARK: - 测试钩子

    var noticeTextForTesting: String { noticeBanner.stringValue }
    var noticeHiddenForTesting: Bool { noticeBanner.isHidden }
    var errorTextForTesting: String { errorBanner.stringValue }
    var errorHiddenForTesting: Bool { errorBanner.isHidden }
    var dirtyForTesting: Bool { isDirty }
    var dirtyDotHiddenForTesting: Bool { dirtyDot.isHidden }
    var formatForTesting: FFTextEditorFormat { format }
    var textForTesting: String { stTextView.text ?? "" }
    var isReadonlyForTesting: Bool { isReadonly }
    var webViewForTesting: WKWebView? { webView }
    var nameTextForTesting: String { nameLabel.stringValue }
    var sourceTextViewForTesting: STTextView { stTextView }
    /// 源码区行号是否真的打开（G07 新增：语法高亮编辑器必须带行号）。
    var showsLineNumbersForTesting: Bool { stTextView.showsLineNumbers }
    /// 当前挂的语法高亮语言（nil = 这个格式不做高亮）。
    /// `TreeSitterLanguage` 不暴露 rawValue / name，用 `String(describing:)` 取 case 名
    /// （实测输出就是 `json` / `markdown` 这些 case 标识）。
    var highlightLanguageForTesting: String? {
        flushPendingHighlightForTesting()
        return appliedHighlightLanguage.map { String(describing: $0) }
    }
    /// 高亮安装已推到下一个 runloop（见 `scheduleHighlightInstall`），
    /// 测试在同一个 runloop 里读状态前必须把它跑完。
    func flushPendingHighlightForTesting() {
        var guardCount = 0
        while pendingHighlightInstall && guardCount < 50 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            guardCount += 1
        }
    }
    var contentModeForTesting: String { contentMode.rawValue }
    var previewToggleTitlesForTesting: [String] {
        (0..<previewToggle.segmentCount).map { previewToggle.label(forSegment: $0) ?? "" }
    }
    /// 预览区文档视图是不是 Textual 渲染出的 Markdown 宿主。
    var markdownPreviewActiveForTesting: Bool { markdownDocument != nil }
    /// 预览区里的 `NSHostingView` 实例（用来判别「正文没变时有没有白白重建」）。
    var markdownHostViewForTesting: NSView? {
        markdownDocument?.subviews.first
    }
    /// 取指定 token 在高亮色板里的最终颜色（判别「相邻 token 是否同值」这条崩溃红线）。
    static func highlightColorForTesting(_ token: String, isDark: Bool) -> NSColor? {
        makeHighlightTheme(isDark: isDark).color(forToken: TokenName(token))
    }
    /// 预览区文档视图是否翻转（非 flipped 会把 Markdown 整段压到卡片底部）。
    var markdownDocumentFlippedForTesting: Bool { markdownDocument?.isFlipped ?? false }
    /// 卡片自身底色（透明会让预览/源码区透出窗口玻璃与桌面壁纸）。
    var cardBackgroundColorForTesting: NSColor? {
        layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    }
    func typeForTesting(_ text: String) {
        stTextView.text = text
        textViewDidChangeText(Notification(name: NSText.didChangeNotification, object: stTextView))
    }
    func formatJSONForTesting() { formatJSONClicked() }
    func saveForTesting() -> Bool { saveNow() }
    var isPreviewingForTesting: Bool { contentMode != .source }
    /// 预览滚动区是否真的可见（判别「预览虽建好但被编辑器盖住」）。
    var previewVisibleForTesting: Bool { !previewScroll.isHidden }
    var editorVisibleForTesting: Bool { !editorScroll.isHidden }
    /// 预览视口高度（钉死创建瞬间 bounds 高度时这里会是 0）。
    var previewViewportHeightForTesting: CGFloat {
        layoutSubtreeIfNeeded()
        return previewScroll.contentView.bounds.height
    }
    var previewToggleHiddenForTesting: Bool { previewToggle.isHidden }
    func togglePreviewForTesting(preview: Bool) { switchPreview(preview: preview) }

    // MARK: - H06 测试钩子（外部打开 / 关闭 / 信息条）
    /// 底部信息条当前文案（编码 · 行数 · 大小）。
    var infoBarTextForTesting: String {
        refreshInfoBar()
        return infoLabel.stringValue
    }
    var infoBarHeightForTesting: CGFloat { infoBar.frame.height }
    var infoBarVisibleForTesting: Bool { !infoBar.isHidden }
    /// 顶栏两枚新钮是否真的挂上且可见。
    var hasExternalOpenButtonForTesting: Bool { openExternallyButton.superview === toolbar }
    var hasCloseButtonForTesting: Bool { closeButton.superview === toolbar }
    var externalOpenButtonIdentifierForTesting: String { openExternallyButton.identifier?.rawValue ?? "" }
    var closeButtonIdentifierForTesting: String { closeButton.identifier?.rawValue ?? "" }
    /// 触发关闭（等价于点 × 或按 Esc）。
    func requestCloseForTesting() { requestClose() }

    // MARK: - 构建

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFTextEditorCardView 不支持 IB 初始化") }

    /// H06：卡片接受第一响应者，Esc 才能经 `cancelOperation` 走到关闭。
    override var acceptsFirstResponder: Bool { true }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        // 卡片必须有 **实心底**：预览区的 NSScrollView 是 drawsBackground = false，
        // 源码区的 STTextView 也不铺底，一旦卡片自身透明，内容区就整块透出窗口玻璃 +
        // 桌面壁纸（2026-11-30 真机实测：Markdown 预览区是纯蓝 rgb(171,204,237)，
        // 正是壁纸 rgb(12,69,157) 经玻璃提亮后的颜色）。
        // 用 operationAreaBackground 令牌（日间近白 / 夜间深蓝灰），与其它工具卡同底。
        layer?.backgroundColor = ffLayerColor(FFDesign.operationAreaBackground, in: effectiveAppearance)
        layer?.ff_applyContinuousCorner(FFVisualTokens.Radius.card)
        layer?.cornerCurve = .continuous

        noticeBanner.font = FFDesign.Text.sm
        noticeBanner.textColor = .systemOrange
        noticeBanner.lineBreakMode = .byTruncatingTail
        noticeBanner.isHidden = true
        noticeBanner.translatesAutoresizingMaskIntoConstraints = false

        errorBanner.font = FFDesign.Text.sm
        errorBanner.textColor = .systemRed
        errorBanner.lineBreakMode = .byTruncatingTail
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false

        dirtyDot.wantsLayer = true
        dirtyDot.layer?.ff_applyContinuousCorner(3)
        dirtyDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        dirtyDot.isHidden = true
        dirtyDot.translatesAutoresizingMaskIntoConstraints = false
        dirtyLabel.font = FFDesign.Text.xs
        dirtyLabel.textColor = .systemOrange
        dirtyLabel.isHidden = true
        dirtyLabel.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = FFDesign.Text.baseEmphasis
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        toolbar.orientation = .horizontal
        toolbar.spacing = 6
        toolbar.alignment = .centerY
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        // R05：`.bezelStyle = .rounded` 的灰底小按钮坐在玻璃卡里读作一块硬塑料，
        // 改为无边框 + 语义色，与卡头极简钮同语言（identifier / tooltip 全部保留）。
        formatButton.bezelStyle = .inline
        formatButton.isBordered = false
        formatButton.controlSize = .small
        formatButton.font = FFDesign.Text.sm
        formatButton.target = self
        formatButton.action = #selector(formatJSONClicked)
        formatButton.identifier = NSUserInterfaceItemIdentifier("ff.editor.format")
        saveButton.bezelStyle = .inline
        saveButton.isBordered = false
        saveButton.contentTintColor = FFAccent.current
        saveButton.controlSize = .small
        saveButton.font = FFDesign.Text.sm
        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        saveButton.identifier = NSUserInterfaceItemIdentifier("ff.editor.save")
        // R05：工具条背景改成一条**悬浮胶囊**，不再是「贴顶的一行裸控件」。
        // 沿用与信息胶囊同一套半透实底（primary 6%），绝不挂 NSGlassEffectView ——
        // 卡片本体壳已经是 NSVisualEffectView 磨砂，玻璃叠玻璃会被采成一团浑灰。
        toolbarCapsuleLayer.backgroundColor = ffLayerColor(
            NSColor.labelColor.withAlphaComponent(0.06),
            in: effectiveAppearance)
        toolbar.wantsLayer = true
        toolbar.layer?.insertSublayer(toolbarCapsuleLayer, at: 0)
        toolbar.addArrangedSubview(nameLabel)
        toolbar.addArrangedSubview(dirtyDot)
        toolbar.addArrangedSubview(dirtyLabel)
        toolbar.addArrangedSubview(NSView())
        // H06：外部打开 / 关闭紧贴右侧按钮组，放在弹簧之后、预览切换之前。
        for (button, icon, tip) in [(openExternallyButton, FFIconName.externalLink, "在外部应用打开"),
                                    (closeButton, FFIconName.x, "关闭预览 (Esc)")] {
            button.bezelStyle = .inline
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = FFIcon.template(icon, size: 12)
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = tip
            button.target = self
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 20).isActive = true
            button.heightAnchor.constraint(equalToConstant: 20).isActive = true
        }
        openExternallyButton.identifier = NSUserInterfaceItemIdentifier("ff.editor.openExternal")
        openExternallyButton.action = #selector(openExternallyClicked)
        closeButton.identifier = NSUserInterfaceItemIdentifier("ff.editor.close")
        closeButton.action = #selector(closeClicked)
        toolbar.addArrangedSubview(openExternallyButton)
        toolbar.addArrangedSubview(closeButton)
        previewToggle.controlSize = .small
        previewToggle.font = FFDesign.Text.sm
        previewToggle.target = self
        previewToggle.action = #selector(previewToggleChanged)
        previewToggle.selectedSegment = 0
        previewToggle.isHidden = true
        // T00g（Plan 07）· 选中段跟随用户强调色。
        //
        // 真机 04 图里「预览 | 源码 | 分屏」的选中段是硬编码系统蓝，而任务中心 10A /
        // 标签管理 9A / 查重 7D 全是紫色强调色 —— 同一窗口里两种强调色，读作「这块是别人家的」。
        // `selectedSegmentBezelColor` 是 AppKit 唯一的官方入口，赋值后系统仍负责描边与内阴影。
        previewToggle.selectedSegmentBezelColor = FFAccent.current
        noteTokens.append(ffObserveSelector(.accentColorChanged, selector: #selector(accentColorDidChange)))
        previewToggle.identifier = NSUserInterfaceItemIdentifier("ff.editor.preview")
        toolbar.addArrangedSubview(formatButton)
        toolbar.addArrangedSubview(saveButton)
        toolbar.insertArrangedSubview(previewToggle, at: toolbar.arrangedSubviews.count - 2)

        // 源码编辑：STTextView 自带 NSTextLayoutManager + 行号槽 + 插件位，
        // 不再手搓 NSTextView 的 textContainer 尺寸与 autoresizing。
        stTextView.font = FFDesign.Text.mono
        stTextView.textColor = .labelColor
        stTextView.isEditable = true
        stTextView.showsLineNumbers = true
        stTextView.highlightSelectedLine = true
        stTextView.gutterView?.drawSeparator = true
        stTextView.delegate = self
        stTextView.textContainer.lineFragmentPadding = 4
        editorScroll.hasVerticalScroller = true
        editorScroll.hasHorizontalScroller = false
        // B12（Plan 08 · M4）：编辑器/预览两个滚动容器统一 overlay 细滚动条。
        // 旧实现只在「滚动时」才隐藏（autohide），静止时右侧仍留一条常驻粗灰槽，
        // 在玻璃卡里读作「嵌了一块老式文本控件」。
        editorScroll.autohidesScrollers = true
        editorScroll.scrollerStyle = .overlay
        editorScroll.drawsBackground = false
        editorScroll.translatesAutoresizingMaskIntoConstraints = false
        editorScroll.documentView = stTextView

        previewScroll.hasVerticalScroller = true
        previewScroll.drawsBackground = false
        previewScroll.autohidesScrollers = true
        previewScroll.scrollerStyle = .overlay
        previewScroll.isHidden = true
        previewScroll.translatesAutoresizingMaskIntoConstraints = false

        contentArea.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(editorScroll)
        contentArea.addSubview(previewScroll)

        // H06：底部轻量信息条（编码 / 行数 / 大小）。
        // 只读一行，不抢焦点，不参与命中测试。
        // R05（2026-12-03，Plan 05）：原来是贴底的 22pt 全宽灰条，等于白占一整行高度。
        // 现在改成右下角极轻悬浮胶囊：不铺满、不压内容、不给卡片再添一条横线。
        // 这里**刻意不用** NSGlassEffectView —— 卡片本体壳是 NSVisualEffectView 磨砂，
        // 再挂一层原生玻璃就是 Apple HIG 明令禁止的「玻璃叠玻璃」，会采成一团浑灰。
        // 用半透实底胶囊表达「浮在内容之上」已经够，视觉上仍读作轻量状态徽标。
        infoBar.wantsLayer = true
        infoBar.layer?.backgroundColor = ffLayerColor(
            NSColor.labelColor.withAlphaComponent(0.06),
            in: effectiveAppearance)
        infoBar.layer?.ff_applyContinuousCorner(11)
        infoBar.translatesAutoresizingMaskIntoConstraints = false
        infoLabel.font = FFDesign.Text.xs
        infoLabel.textColor = .tertiaryLabelColor
        infoLabel.lineBreakMode = .byTruncatingTail
        infoLabel.translatesAutoresizingMaskIntoConstraints = false
        infoBar.addSubview(infoLabel)

        addSubview(noticeBanner)
        addSubview(errorBanner)
        addSubview(toolbar)
        addSubview(contentArea)
        addSubview(infoBar)

        fullEditorConstraints = [
            editorScroll.topAnchor.constraint(equalTo: contentArea.topAnchor),
            editorScroll.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            editorScroll.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            editorScroll.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
        ]
        fullPreviewConstraints = [
            previewScroll.topAnchor.constraint(equalTo: contentArea.topAnchor),
            previewScroll.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            previewScroll.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            previewScroll.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
        ]
        splitConstraints = [
            editorScroll.topAnchor.constraint(equalTo: contentArea.topAnchor),
            editorScroll.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            editorScroll.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
            editorScroll.trailingAnchor.constraint(equalTo: contentArea.centerXAnchor, constant: -4),
            previewScroll.topAnchor.constraint(equalTo: contentArea.topAnchor),
            previewScroll.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            previewScroll.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
            previewScroll.leadingAnchor.constraint(equalTo: contentArea.centerXAnchor, constant: 4),
        ]

        NSLayoutConstraint.activate([
            noticeBanner.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            noticeBanner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            noticeBanner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            errorBanner.topAnchor.constraint(equalTo: noticeBanner.bottomAnchor, constant: 4),
            errorBanner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            errorBanner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            toolbar.topAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: 6),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            toolbar.heightAnchor.constraint(equalToConstant: 22),
            dirtyDot.widthAnchor.constraint(equalToConstant: 6),
            dirtyDot.heightAnchor.constraint(equalToConstant: 6),

            contentArea.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
            contentArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            // R05：正文吃满到卡底 —— 信息胶囊浮在正文之上，不再切掉 22pt 内容高度。
            // 卡片内正文滚动到最底时，胶囊是覆盖层而非「压住最后一行」：胶囊自身
            // 只占 22pt 高，且 `infoBar` 不参与命中（见 hitTest）。
            contentArea.bottomAnchor.constraint(equalTo: bottomAnchor),

            // P1-8：旧偏移 -8 让「共 1 行 · UTF-8」胶囊正好压在窗口级底坞右下圆钮上。
            // 抬到底坞安全区之上（-60 = 22pt 胶囊 + 底坞圆钮占位 + 呼吸间距），
            // 预览卡默认宽度下不再与任何底坞圆钮重叠。
            infoBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            infoBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -60),
            infoBar.heightAnchor.constraint(equalToConstant: 22),

            infoLabel.leadingAnchor.constraint(equalTo: infoBar.leadingAnchor, constant: 9),
            infoLabel.trailingAnchor.constraint(equalTo: infoBar.trailingAnchor, constant: -9),
            infoLabel.centerYAnchor.constraint(equalTo: infoBar.centerYAnchor),
        ])
        applyContentMode()
    }

    override func layout() {
        super.layout()
        // R05：工具条胶囊底跟随动作组实际宽度/高度（比动作组每边多 8 / 4pt 的呼吸量）。
        //
        // S05（2026-12-04，Plan 06）：胶囊只包**右侧动作组**，不再横贯整卡。
        // 旧实现取 toolbar.frame（左右各锚 -12、铺满卡宽），于是卡头下方出现一条
        // 贯穿整宽的空灰圆角长条，左 85% 全是空白、最右才挤着几个钮（真机 06 图）。
        // 现在按「可见动作按钮」的并集算矩形，名字标签与弹性占位留在胶囊之外。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // R07：动作组是 toolbar（NSStackView）的 arrangedSubviews，它们的 frame 由
        // toolbar 自己的布局过程赋值。卡片的 layout() 只保证 toolbar 这一层就位，
        // 若 toolbar 的布局被推迟，这里读到的并集仍是旧几何 —— 先把它强制排完再量。
        toolbar.layoutSubtreeIfNeeded()
        let r = actionClusterFrameInToolbar()
        guard r.width > 1, r.height > 1 else {
            toolbarCapsuleLayer.isHidden = true
            return
        }
        let rect = CGRect(x: r.minX - 8, y: r.minY - 4, width: r.width + 16, height: r.height + 8)
        toolbarCapsuleLayer.frame = rect
        toolbarCapsuleLayer.ff_applyContinuousCorner(rect.height / 2)
        toolbarCapsuleLayer.isHidden = false
    }

    /// S05：右侧动作组在 toolbar 坐标系里的并集矩形（只统计可见按钮）。
    ///
    /// 不另设容器视图包这些按钮：hasExternalOpenButtonForTesting 与
    /// hasCloseButtonForTesting 断言的是 superview === toolbar，改父视图会打红。
    /// 按 frame 求并集是纯几何计算，视图树零改动。
    private func actionClusterFrameInToolbar() -> CGRect {
        let members: [NSView] = [openExternallyButton, closeButton, previewToggle,
                                 formatButton, saveButton]
        var union = CGRect.null
        for view in members where !view.isHidden && view.frame.width > 0.5 {
            let f = view.convert(view.bounds, to: toolbar)
            union = union.isNull ? f : union.union(f)
        }
        return union.isNull ? .zero : union
    }

    /// S05 测试钩子：胶囊宽度（供断言「不再画满整卡」）。
    var toolbarCapsuleWidthForTesting: CGFloat { toolbarCapsuleLayer.frame.width }
    /// S05 测试钩子：胶囊右沿距工具条右沿的间距（应贴右，不越界）。
    var toolbarCapsuleTrailingGapForTesting: CGFloat {
        toolbar.bounds.width - toolbarCapsuleLayer.frame.maxX
    }

    // MARK: - 打开文件

    /// 打开一个文件：决定格式、可编辑性与只读提示。
    private var version: FFDocumentVersion?
    private var documentID = UUID()
    private var saving = false

    func openAsync(url: URL) { load(url: url, background: true) }
    func open(url: URL) { load(url: url, background: false) }

    private func load(url: URL, background: Bool) {
        let id = UUID()
        documentID = id
        version = nil
        saving = false
        stTextView.isEditable = false
        saveButton.isEnabled = false
        self.url = url
        nameLabel.stringValue = url.lastPathComponent
        nameLabel.toolTip = url.path
        let fmt = FFTextFilePolicy.format(forExtension: url.pathExtension) ?? .plainText
        format = fmt
        if background {
            DispatchQueue.global(qos: .userInitiated).async {
                let before = FFDocumentVersion(url)
                let result = FFTextFilePolicy.load(url: url)
                DispatchQueue.main.async {
                    guard self.documentID == id else { return }
                    self.version = before
                    self.setContent(result)
                }
            }
        } else {
            version = FFDocumentVersion(url)
            setContent(FFTextFilePolicy.load(url: url))
        }
    }

    /// 直接把文本喂进卡片（测试与新建文件用）。
    func setContent(_ result: FFTextFilePolicy.LoadResult) {
        loadResult = result
        hideError()
        setDirty(false)
        // **先定展示态、再灌正文**：Markdown / HTML 一打开就是预览态，编辑器是隐藏的；
        // 若先灌正文，`setSourceText` 会在隐藏的编辑器上挂 Tree-sitter 插件，
        // 异步回调随后往隐藏容器写临时属性 → 真机 NSRangeException abort。
        if format == .html {
            contentMode = .preview
            renderHTMLPreview()
        } else if format == .markdown {
            contentMode = .preview
        } else {
            contentMode = .source
        }
        switch result {
        case let .editable(text, _):
            isReadonly = false
            noticeBanner.isHidden = true
            setSourceText(text)
            stTextView.isEditable = true
        case let .readonlyPreview(text, bytes):
            isReadonly = true
            noticeBanner.stringValue = result.noticeText ?? ""
            noticeBanner.isHidden = false
            setSourceText(text)
            stTextView.isEditable = false
            _ = bytes
        case .unsupported:
            isReadonly = true
            noticeBanner.stringValue = result.noticeText ?? ""
            noticeBanner.isHidden = false
            setSourceText("")
            stTextView.isEditable = false
        case let .unreadable(reason):
            isReadonly = true
            noticeBanner.stringValue = reason
            noticeBanner.isHidden = false
            setSourceText("")
            stTextView.isEditable = false
        }
        formatButton.isHidden = format != .json
        saveButton.isEnabled = !isReadonly
        configurePreviewToggle()
        syncPreviewToggleSelection()
        applyContentMode()
    }

    /// 写源码区并装对应语言的 Tree-sitter 高亮插件。
    ///
    /// **必须先摘插件再换正文**（2026-11-30 真机崩溃 SIGABRT）：换正文时旧插件仍在位，
    /// 它对**旧正文**发起的 Tree-sitter 解析是异步的，结果回来时正文已是新内容，
    /// token 区间越界 → NSTextLayoutManager addTemporaryAttribute 抛 NSRangeException
    /// 直接 abort（栈顶 STTextViewSystemInterface.applyStyle）。
    private func setSourceText(_ text: String) {
        isApplyingContent = true
        lastRenderedMarkdown = nil
        removeHighlightPlugin()
        stTextView.text = text
        isApplyingContent = false
        syncHighlightWithEditorVisibility()
    }

    /// 摘掉当前高亮插件（幂等）。
    private func removeHighlightPlugin() {
        if let neonPluginID {
            stTextView.removePlugin(neonPluginID)
            self.neonPluginID = nil
        }
        appliedHighlightLanguage = nil
    }

    // MARK: - 语法高亮

    private var appliedHighlightLanguage: TreeSitterLanguage?
    /// 高亮安装代次：连续打开文件时只允许最后一代装插件。
    private var highlightGeneration: Int = 0
    /// 是否还有一代高亮安装排在主队列上（测试钩子据此等待）。
    private var pendingHighlightInstall = false

    /// 只对「有解析器且体量可控」的文本装高亮：树解析是同步的，
    /// 512KB 只读片段或 2MB 可编辑文本全量解析会卡住主线程，故上限 200KB。
    ///
    /// **必须等正文落定、布局算完之后再挂**（2026-11-30 真机 SIGABRT 修复）：
    /// `NeonPlugin` 的 Coordinator 在 init 里就对全文发起一次解析并立刻回调
    /// `applyStyle`，若此时文本容器还没完成布局，`addTemporaryAttribute` 的区间会越界。
    /// 同步挂插件即使先 layout 也在真机上崩过，故推到下一个 runloop 再挂，
    /// 并用代次号丢弃过期请求（连续打开 A→B 时只允许最后一份装高亮）。
    private func scheduleHighlightInstall() {
        highlightGeneration &+= 1
        let generation = highlightGeneration
        let text = stTextView.text ?? ""
        pendingHighlightInstall = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.highlightGeneration == generation else { return }
            self.pendingHighlightInstall = false
            self.installHighlightPluginIfNeeded(for: text)
        }
    }

    /// 只有在「编辑器可见」时才装高亮。
    ///
    /// 根因（2026-11-30 真机 SIGABRT）：Markdown / HTML 打开即进预览态，编辑器是隐藏的，
    /// 但 `setSourceText` 已经把 Neon 插件挂上；Tree-sitter 异步回调随后往**隐藏的**
    /// 文本容器写临时属性 → `addTemporaryAttribute` 抛 NSRangeException 直接 abort。
    /// 故：不可见就摘掉，等切回源码/分屏再补。
    private func syncHighlightWithEditorVisibility() {
        let editorVisible = contentMode == .source || contentMode == .split
        guard editorVisible else {
            removeHighlightPlugin()
            highlightGeneration &+= 1
            return
        }
        scheduleHighlightInstall()
    }

    private func installHighlightPluginIfNeeded(for text: String) {
        removeHighlightPlugin()
        guard contentMode == .source || contentMode == .split else { return }
        guard text.utf8.count <= Self.maxHighlightBytes else { return }
        guard let language = highlightLanguage() else { return }
        layoutSubtreeIfNeeded()
        stTextView.layoutSubtreeIfNeeded()
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        neonPluginID = stTextView.addPlugin(NeonPlugin(theme: Self.makeHighlightTheme(isDark: isDark), language: language))
        appliedHighlightLanguage = language
    }

    /// 自建语法高亮色板（**绝不能用 `Theme.default`**）。
    ///
    /// 2026-11-30 真机 SIGABRT 的根因（本轮探针矩阵实证）：Neon 把 token 颜色当
    /// **rendering attribute** 喂给 `NSTextLayoutManager.addRenderingAttribute`，
    /// `_NSTextAttributeStorage` 在合并相邻 run 时会把**值不相同**的两个颜色判成同段，
    /// 取到 nil 后塞进 `+[NSArray arrayWithObjects:count:]` →
    /// `attempt to insert nil object from objects[0]` → NSInvalidArgumentException → abort。
    ///
    /// 探针结论（同版本 STTextView 2.4.1 + Neon 0.8.1，7 组配置各 3–5 次复跑）：
    /// - 崩溃与字体、语言、可见性、布局先后**无关**（这四项全部翻转过，签名不变）。
    /// - 只与「同一段文本上相邻 token 的取色是否完全相同」有关：
    ///   全色板取同一色 → 存活；`plain` 与 `operator`/`punctuation.special` 取值不同
    ///   （`#`、`**`、代码围栏就落在这些 token 上，与 plain 区段相邻）→ 必崩。
    /// 故此处：手写 sRGB 常量（`FFDesign.Code`），并且**让 `operator` 与
    /// `punctuation.special` 直接复用 `plain`**，保证相邻段同值、可安全合并。
    private static func makeHighlightTheme(isDark: Bool) -> Theme {
        typealias C = FFDesign.Code
        let plain = isDark ? C.Dark.plain : C.Light.plain
        let keyword = isDark ? C.Dark.keyword : C.Light.keyword
        let string = isDark ? C.Dark.string : C.Light.string
        let number = isDark ? C.Dark.number : C.Light.number
        let comment = isDark ? C.Dark.comment : C.Light.comment
        let type = isDark ? C.Dark.type : C.Light.type
        let function = isDark ? C.Dark.function : C.Light.function
        let title = isDark ? C.Dark.title : C.Light.title
        let literal = isDark ? C.Dark.literal : C.Light.literal
        let variable = isDark ? C.Dark.variable : C.Light.variable

        let colors: [String: NSColor] = [
            "plain": plain,
            "variable": variable,
            "variable.builtin": variable,
            "keyword": keyword,
            "keyword.function": keyword,
            "keyword.return": keyword,
            "include": keyword,
            "string": string,
            "number": number,
            "boolean": number,
            "comment": comment,
            "type": type,
            "constructor": type,
            "function.call": function,
            "method": function,
            "parameter": variable,
            // operator / punctuation.special 必须与 plain 同色：
            // 真机实测（2026-11-30 17:5x）把这两个 token 与 plain 取不同色时，
            // Neon 的渲染属性路径仍会在 _NSTextAttributeStorage 里塞入 nil 而 abort；
            // 二者覆盖的正是 # / ** / 代码围栏这些标记字符，与 plain 区段相邻，
            // 同色后合并成同一 run，崩溃消失且观感无损失（标记字符本就该弱化）。
            "operator": plain,
            "punctuation.special": plain,
            "text.title": title,
            "text.literal": literal,
        ]

        let mono = FFDesign.Text.mono
        let monoBold = NSFont.monospacedSystemFont(ofSize: mono.pointSize, weight: .semibold)
        var fonts: [String: NSFont] = [:]
        for name in colors.keys { fonts[name] = mono }
        // 标题与关键字加粗，字形层次不靠颜色堆叠。
        fonts["text.title"] = monoBold
        fonts["keyword"] = monoBold
        fonts["keyword.function"] = monoBold
        fonts["keyword.return"] = monoBold

        return Theme(colors: Theme.Colors(colors: colors), fonts: Theme.Fonts(fonts: fonts))
    }

    /// 外观切换后重装高亮：色板是安装时按 appearance 解析成静态色写入的，
    /// 不重装就会停在旧主题的配色上。
    ///
    /// B12（Plan 08 · M4）：同一次回调里也重刷工具条胶囊与底部信息条 —— 两者都是
    /// 按「当时的 effectiveAppearance」解析出的 CGColor，不重刷会在深色下留浅底。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // 底色是按外观解析后写进 layer 的死值，切主题必须重刷。
        layer?.backgroundColor = ffLayerColor(FFDesign.operationAreaBackground, in: effectiveAppearance)
        previewToggle.selectedSegmentBezelColor = FFAccent.current
        infoBar.layer?.backgroundColor = ffLayerColor(
            NSColor.labelColor.withAlphaComponent(0.06), in: effectiveAppearance)
        invalidateToolbarCapsule()
        guard appliedHighlightLanguage != nil else { return }
        scheduleHighlightInstall()
    }

    private static let maxHighlightBytes = 200 * 1024

    /// T00g（Plan 07）：强调色变更后同步分段控件的选中段底色。
    ///
    /// 单测里 `selectedSegmentBezelColor` 本身可读回，所以这条接线是可断言的；
    /// 之所以还要监听而不是每次重设：设置卡改色后本卡可能已在屏，不刷新会留旧色。
    @objc private func accentColorDidChange() {
        previewToggle.selectedSegmentBezelColor = FFAccent.current
    }

    /// 格式 + 后缀 → Tree-sitter 语言；TXT / LOG 无解析器返回 nil（不做高亮）。
    private func highlightLanguage() -> TreeSitterLanguage? {
        switch format {
        case .json: return .json
        case .html: return .html
        case .markdown: return .markdown
        case .plainText:
            switch url?.pathExtension.lowercased() ?? "" {
            case "yml", "yaml": return .yaml
            default: return nil
            }
        }
    }

    // MARK: - 内容区排布

    /// HTML 两态、Markdown 三态、其余格式恒源码（切换控件一并隐藏）。
    private func configurePreviewToggle() {
        let titles: [String]
        switch format {
        case .html: titles = ["预览", "源码"]
        case .markdown: titles = ["预览", "源码", "分屏"]
        case .json, .plainText: titles = []
        }
        guard !titles.isEmpty else {
            previewToggle.isHidden = true
            previewToggle.segmentCount = 0
            // R07（2026-12-04，Plan 07 真机取证）：显示/隐藏分段控件会改变动作组宽度，
            // 工具条胶囊层的 frame 只在 layout() 里重算。这里不显式置位，
            // 胶囊会停在「只有名字标签可见」时的旧矩形，卡头下方留下一条空灰胶囊。
            needsLayout = true
            return
        }
        previewToggle.isHidden = false
        previewToggle.segmentCount = titles.count
        for (index, title) in titles.enumerated() {
            previewToggle.setLabel(title, forSegment: index)
            previewToggle.setWidth(0, forSegment: index)
        }
        invalidateToolbarCapsule()
    }

    /// R07（2026-12-04，Plan 07 真机取证）· 工具条胶囊层重算。
    ///
    /// 胶囊层的 frame 只在 layout() 里按「可见动作组」的并集算。分段控件从隐藏变可见时，
    /// 它自己的 frame 要等这一轮 Auto Layout 结束才被赋值 —— 当场只置 needsLayout，
    /// 布局发生在 frame 赋好之前，并集里仍然没有它，胶囊就停在旧矩形（真机留下一条空灰胶囊）。
    /// 因此同步置位一次、再在下一个 runloop 追加一次，保证拿到的是最终动作组宽度。
    private func invalidateToolbarCapsule() {
        needsLayout = true
        DispatchQueue.main.async { [weak self] in
            self?.needsLayout = true
        }
    }

    /// 把当前 contentMode 投回分段控件（不然程序改了态、控件还停在旧段）。
    private func syncPreviewToggleSelection() {
        guard !previewToggle.isHidden else { return }
        switch contentMode {
        case .preview: previewToggle.selectedSegment = 0
        case .source: previewToggle.selectedSegment = 1
        case .split: previewToggle.selectedSegment = 2
        }
    }

    /// 启停整套约束切排布；预览态先确保预览内容真的被渲染。
    private func applyContentMode() {
        let showEditor = contentMode == .source || contentMode == .split
        let showPreview = contentMode == .preview || contentMode == .split
        editorScroll.isHidden = !showEditor
        previewScroll.isHidden = !showPreview
        NSLayoutConstraint.deactivate(fullEditorConstraints)
        NSLayoutConstraint.deactivate(fullPreviewConstraints)
        NSLayoutConstraint.deactivate(splitConstraints)
        switch contentMode {
        case .source: NSLayoutConstraint.activate(fullEditorConstraints)
        case .preview: NSLayoutConstraint.activate(fullPreviewConstraints)
        case .split: NSLayoutConstraint.activate(splitConstraints)
        }
        if showPreview { renderPreviewIfNeeded() }
        // 高亮插件只允许在编辑器真正可见时在位：预览态里继续挂着，
        // Tree-sitter 的异步回调会往已隐藏的文本容器写临时属性（真机 NSRangeException）。
        syncHighlightWithEditorVisibility()
        refreshInfoBar()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncEmbeddedChrome()
        guard window != nil else { return }
        // 卡片是先建后挂：挂上窗口后布局才成立，此时补装高亮。
        syncHighlightWithEditorVisibility()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        syncEmbeddedChrome()
    }

    /// R05（2026-12-03，Plan 05）· 消灭双层卡头。
    ///
    /// 这张编辑器被塞进 `FFWorkspaceCardView` 时，外层卡头已经写了文件名与关闭钮，
    /// 内层再画一遍就是「两层卡头 + 两个 ×」。用 `FFCardSurfaceContext.isInsideCard`
    /// 沿 superview 链判定（不用状态位，卡片换绑/退出接管都自动成立），
    /// 独立窗口/离屏单测里仍然显示 —— `nameTextForTesting` 一类断言不受影响。
    private func syncEmbeddedChrome() {
        let embedded = FFCardSurfaceContext.isInsideCard(self)
        nameLabel.isHidden = embedded
        closeButton.isHidden = embedded
        // R07：两个按钮的显隐同样改变动作组并集，胶囊层必须重算一次。
        invalidateToolbarCapsule()
    }

    @objc private func previewToggleChanged() {
        switch previewToggle.selectedSegment {
        case 0: contentMode = .preview
        case 1: contentMode = .source
        case 2: contentMode = .split
        default: contentMode = .source
        }
        applyContentMode()
    }

    /// 预览（沙盒渲染 / Markdown 渲染）/ 源码（可编辑）/ 分屏之间切换。
    /// 非 HTML、非 Markdown 恒走编辑器。
    func switchPreview(preview: Bool) {
        guard format == .html || format == .markdown else {
            contentMode = .source
            syncPreviewToggleSelection()
            applyContentMode()
            return
        }
        contentMode = preview ? .preview : .source
        syncPreviewToggleSelection()
        applyContentMode()
    }

    /// 三态直切（Markdown 分屏也从这里进）。
    func setContentMode(_ mode: ContentMode) {
        guard format == .html || format == .markdown else {
            contentMode = .source
            applyContentMode()
            return
        }
        contentMode = format == .html && mode == .split ? .preview : mode
        syncPreviewToggleSelection()
        applyContentMode()
    }

    // MARK: - 预览渲染

    private func renderPreviewIfNeeded() {
        switch format {
        case .html:
            if webView == nil { renderHTMLPreview() }
        case .markdown:
            renderMarkdownPreview()
        case .json, .plainText:
            break
        }
    }

    // MARK: - HTML 预览（禁 JS + 拦外链）

    private func renderHTMLPreview() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        previewScroll.documentView = web
        // 尺寸必须跟 clipView 走，不能钉成创建瞬间的 bounds 高度——
        // 那时窗口还没布局，`contentView.bounds.height` 恒为 0，WebView 会塌成一条线
        // （真机 AX 实测预览滚动区高 0pt，靠 WebArea 固有高度撑着才勉强可见）。
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: previewScroll.contentView.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: previewScroll.contentView.trailingAnchor),
            web.topAnchor.constraint(equalTo: previewScroll.contentView.topAnchor),
            web.bottomAnchor.constraint(equalTo: previewScroll.contentView.bottomAnchor),
        ])
        webView = web
        web.loadHTMLString(stTextView.text ?? "", baseURL: nil)
    }

    /// 纯策略：只有首帧（无 URL / about:blank）放行，其余 http/https/file 外链全拦。
    ///
    /// 抽成静态纯函数是为了让「拦外链」这条安全铁律能脱离 WKNavigationAction
    /// （系统不暴露可构造的初始化器）被直接单测钉死，而不是只靠 delegate 间接覆盖。
    static func navigationPolicy(for url: URL?) -> WKNavigationActionPolicy {
        guard let url else { return .allow } // about:blank 首帧
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "about" || scheme.isEmpty { return .allow }
        return .cancel
    }

    /// 只放行本地首帧加载，其余（http/https/file 外链）全部拦掉。
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let policy = Self.navigationPolicy(for: url)
        decisionHandler(policy)
        if policy == .cancel, let url {
            showError("卡内预览拦下了外部链接：\(url.absoluteString)")
        }
    }

    // MARK: - Markdown 预览（Textual）

    private func renderMarkdownPreview() {
        let markdown = stTextView.text ?? ""
        if markdownDocument != nil, markdown == lastRenderedMarkdown { return }
        lastRenderedMarkdown = markdown
        let host = NSHostingView(rootView: AnyView(
            StructuredText(markdown: markdown)
                // H06：GitHub 样式让表格有真边框、代码块有底色与圆角，深色下也不糊成一片。
                .textual.structuredTextStyle(.gitHub)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        ))
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        // 文档视图必须 **flipped**：NSScrollView 默认按非翻转坐标系摆放 documentView，
        // 而这里只钉了 top/leading/width 三条约束，非 flipped 时 Auto Layout 把内容压到
        // 文档底部（真机实测：整段 Markdown 贴在卡片最下沿，上方全是空白）。
        let document = FFFlippedDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: document.topAnchor),
            host.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        previewScroll.documentView = document
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: previewScroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: previewScroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: previewScroll.contentView.widthAnchor),
        ])
        markdownDocument = document
        webView = nil
    }

    // MARK: - 编辑与保存

    func textViewDidChangeText(_ notification: Notification) {
        guard !isApplyingContent else { return }
        guard !isReadonly else { return }
        setDirty(true)
        hideError()
        if contentMode != .source { renderPreviewIfNeeded() }
    }

    @objc private func formatJSONClicked() {
        guard format == .json else { return }
        switch FFJSONFormatter.format(stTextView.text ?? "") {
        case let .success(pretty):
            isApplyingContent = true
            stTextView.text = pretty
            isApplyingContent = false
            setDirty(true)
            hideError()
            onStatus?("JSON 已格式化")
        case let .failure(failure):
            showError(failure.localizedText)
        }
    }

    @objc private func saveClicked() { saveAsync() }

    func saveAsync(onSaved: (() -> Void)? = nil) {
        guard !saving else { return }
        guard let url, !isReadonly, let version else {
            showError("无法核实原件，不能保存")
            return
        }
        let text = stTextView.text ?? ""
        let id = documentID
        saving = true
        saveButton.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try version.save(text, to: url) }
            DispatchQueue.main.async {
                guard id == self.documentID else { return }
                self.saving = false
                self.saveButton.isEnabled = true
                switch result {
                case .success(let next):
                    self.version = next
                    guard text == (self.stTextView.text ?? "") else { return }
                    self.setDirty(false)
                    self.hideError()
                    self.onStatus?("已保存 " + url.lastPathComponent)
                    onSaved?()
                case .failure(let error):
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    /// ⌘S 与「保存」按钮唯一出口：原子写入 + dirty 复位。
    @discardableResult
    func saveNow() -> Bool {
        guard let url else { return false }
        guard !isReadonly else {
            showError("这份文件是只读打开的，不能保存")
            return false
        }
        do {
            guard !saving, let baseline = version else { showError("无法核实原件"); return false }
            version = try baseline.save(stTextView.text ?? "", to: url)
            setDirty(false)
            hideError()
            onStatus?("已保存 \(url.lastPathComponent)")
            return true
        } catch {
            showError("保存失败：\(error.localizedDescription)")
            return false
        }
    }

    /// 宿主查询：焦点卡有未保存修改时关闭前要动词化确认。
    var hasUnsavedChanges: Bool { isDirty }

    // MARK: - H06：外部打开 / 关闭 / 底部信息条

    /// 用系统默认应用打开同一个文件（Markdown 常要用编辑器、HTML 要用浏览器看真效果）。
    @objc private func openExternallyClicked() {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func closeClicked() {
        requestClose()
    }

    /// Esc 关闭卡片：`cancelOperation` 走响应链，STTextView 把 Esc 交给上层时才会到这里；
    /// 编辑器自己吃掉 Esc 的情况下靠 `keyDown` 兜底（见下）。
    override func cancelOperation(_ sender: Any?) {
        requestClose()
    }

    override func keyDown(with event: NSEvent) {
        // 53 = Escape。只在卡片自身拿到按键时处理，不抢编辑器的输入。
        if event.keyCode == 53 {
            requestClose()
            return
        }
        super.keyDown(with: event)
    }

    private func requestClose() {
        guard let onRequestClose else { return }
        // 有未保存修改时先确认，避免一键关掉丢掉正文。
        guard isDirty else {
            onRequestClose()
            return
        }
        // Wave 4A · W4A-3.1：卡片级 L1 三钮确认。
        //
        // 旧实现是 `runModal()` —— 那会在主线程开独立 run loop，
        // 单测里必须专门绕开，且无法做成玻璃观感。
        // 现在三钮顺序按「保存并关闭 / 直接关闭 / 取消」，主操作是保存。
        var model = FFGlassDialogModel(
            title: "还有未保存的修改",
            message: "关闭后这些修改会丢失。",
            iconSymbol: "exclamationmark.triangle.fill")
        model.buttons = [
            .primary("保存并关闭") { },
            .destructive("直接关闭") { },
            .cancel { },
        ]
        let scope: FFGlassDialogScope = {
            if let wc = window?.windowController as? MainWindowController,
               let cardID = wc.cardDeck.focusedCardIDForQA {
                return .card(cardID)
            }
            return .window
        }()
        FFGlassDialogHost.present(model, scope: scope) { [weak self] index in
            guard let self else { return }
            switch index {
            case 0:
                self.saveAsync(onSaved: onRequestClose)
            case 1:
                onRequestClose()
            default:
                // 取消：什么都不做，编辑内容原样保留。
                break
            }
        }
    }

    /// 底部信息条：编码 / 行数 / 大小。三个值都从当前真实内容算，不做缓存。
    func refreshInfoBar() {
        let text = stTextView.text ?? ""
        let lines = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        var parts = ["UTF-8", "\(lines) 行"]
        if let result = loadResult {
            let bytes: Int?
            switch result {
            case let .editable(_, byteCount): bytes = byteCount
            case let .readonlyPreview(_, byteCount): bytes = byteCount
            case .unsupported, .unreadable: bytes = nil
            }
            if let bytes {
                parts.append(FFTextFilePolicy.sizeText(bytes))
            }
        }
        if isReadonly { parts.append("只读") }
        infoLabel.stringValue = parts.joined(separator: " · ")
    }

    private func setDirty(_ dirty: Bool) {
        guard isDirty != dirty else { return }
        isDirty = dirty
        dirtyDot.isHidden = !dirty
        dirtyLabel.isHidden = !dirty
        refreshInfoBar()
        onDirtyChanged?(dirty)
    }

    private func showError(_ text: String) {
        errorBanner.stringValue = text
        errorBanner.isHidden = text.isEmpty
    }

    private func hideError() { showError("") }
}
