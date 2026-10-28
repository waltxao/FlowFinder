import AppKit

/// 单栏大标题区（B2 §3.4）：22pt 标题 + 计数 + 56pt 搜索胶囊。
/// 双栏/工具标签下由控制器把高度收为 0，标题区隐藏。
final class FFPaneTitleHeaderView: NSView, NSSearchFieldDelegate {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let searchCapsule = NSView()
    private let searchField = NSSearchField()
    private var suppressSearchCallback = false

    var onSearchQueryChanged: ((String) -> Void)?
    var onSearchSubmit: (() -> Void)?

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

        searchCapsule.wantsLayer = true
        searchCapsule.layer?.backgroundColor = FFDesign.operationAreaElevated.cgColor
        searchCapsule.layer?.cornerRadius = FFMainWindowMetrics.searchCapsuleHeight / 2
        searchCapsule.layer?.borderWidth = 1
        searchCapsule.layer?.borderColor = NSColor.separatorColor.cgColor
        searchCapsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchCapsule)

        let icon = NSImageView()
        icon.image = FFChromeIcon.image(.search, size: 16)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.addSubview(icon)

        searchField.placeholderString = "搜索"
        searchField.font = FFDesign.Text.base
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .default
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchSubmitted)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.addSubview(searchField)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),

            searchCapsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            searchCapsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            searchCapsule.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            searchCapsule.heightAnchor.constraint(equalToConstant: FFMainWindowMetrics.searchCapsuleHeight),
            searchCapsule.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            icon.leadingAnchor.constraint(equalTo: searchCapsule.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: searchCapsule.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),

            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: searchCapsule.trailingAnchor, constant: -18),
            searchField.centerYAnchor.constraint(equalTo: searchCapsule.centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 24),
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

    func setQuery(_ query: String) {
        guard searchField.stringValue != query else { return }
        suppressSearchCallback = true
        searchField.stringValue = query
        suppressSearchCallback = false
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    var searchFieldForTesting: NSSearchField { searchField }
    var titleForTesting: String { titleLabel.stringValue }
    var countForTesting: String { countLabel.stringValue }

    func controlTextDidChange(_ obj: Notification) {
        guard !suppressSearchCallback else { return }
        onSearchQueryChanged?(searchField.stringValue)
    }

    @objc private func searchSubmitted() {
        onSearchSubmit?()
    }
}
