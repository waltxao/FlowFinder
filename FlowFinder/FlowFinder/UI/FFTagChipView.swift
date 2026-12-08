import AppKit

/// 列表与网格共用的标签 chip（B2 §3.5）：色点 + 名称，不只靠颜色。
final class FFTagChipView: NSView {
    let tagItem: Tag
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")

    init(tag: Tag) {
        self.tagItem = tag
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.ff_applyContinuousCorner(9)
        layer?.borderWidth = 1

        dot.wantsLayer = true
        dot.layer?.ff_applyContinuousCorner(3)
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)

        label.stringValue = tagItem.name
        label.font = FFDesign.Text.sm
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 18),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(tagItem.name)
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    var tagNameForTesting: String { label.stringValue }
    /// 原始 hex 对应的 NSColor；空 hex（无色）返回 nil。
    var tagColorForTesting: NSColor? { NSColor(hex: tagItem.color) }
    var isDotVisibleForTesting: Bool { !dot.isHidden }
    var backgroundColorForTesting: NSColor? {
        layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    }

    private func applyColors() {
        let resolved = TagColor.fromHex(tagItem.color)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if resolved == .none {
                // 空 hex = 无色：中性底、不画色点，不能回退成 systemBlue。
                dot.isHidden = true
                layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
                layer?.borderColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.35).cgColor
                label.textColor = .labelColor
                return
            }
            dot.isHidden = false
            let color = NSColor(hex: tagItem.color) ?? FFTagColorPalette.nsColor(for: resolved) ?? .systemBlue
            layer?.backgroundColor = color.withAlphaComponent(0.15).cgColor
            layer?.borderColor = color.withAlphaComponent(0.25).cgColor
            dot.layer?.backgroundColor = color.cgColor
            label.textColor = .labelColor
        }
    }
}
