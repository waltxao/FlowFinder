import AppKit

/// 单栏大标题区（B2 §3.4）：22pt 标题 + 计数。
/// 搜索统一放在 26pt 工具栏，大标题区不再重复提供搜索框。
/// 双栏/工具标签下由控制器把高度收为 0，标题区隐藏。
final class FFPaneTitleHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        titleLabel.font = FFDesign.Text.largeTitle
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        countLabel.font = FFDesign.Text.caption
        countLabel.textColor = .secondaryLabelColor
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
        ])

        setAccessibilityElement(false)
        titleLabel.setAccessibilityLabel("当前文件夹")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, count: Int) {
        titleLabel.stringValue = title
        countLabel.stringValue = "\(count) 项"
    }

    var titleForTesting: String { titleLabel.stringValue }
    var countForTesting: String { countLabel.stringValue }
}