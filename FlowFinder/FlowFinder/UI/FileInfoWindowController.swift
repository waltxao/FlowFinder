import Cocoa
import UniformTypeIdentifiers

import SwiftUI

private struct FFInfoSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let radius = FFGlassDialogMetrics.modalCornerRadius
        Color.clear
            .ffAccentAmbientWash(cornerRadius: radius)
            .background(FFUnifiedFloatingSurface(cornerRadius: radius))
            .ffAccentAmbientRimAndGlow(cornerRadius: radius)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(FFGlassDialogMetrics.topRim(isDark: colorScheme == .dark),
                              lineWidth: FFGlassDialogMetrics.topRimWidth))
            .ignoresSafeArea()
    }
}

private final class FFInfoClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// 仿 macOS 访达"显示简介"独立窗口
///
/// 显示文件的图标、名称、种类、大小、位置、创建/修改日期、标签和权限信息。
/// 文件夹大小异步计算，避免阻塞主线程。
/// 使用共用浮窗底板，保留可调整大小的独立原生窗口。
public class FileInfoWindowController: NSWindowController {

    // MARK: - State

    private var filePath: String

    /// 简介窗图标的解码尺寸（W4C-5：与占位图同一尺寸，避免回填时尺寸跳变）。
    private enum FFInfoWindowMetrics {
        static let iconPointSize: CGFloat = 150
    }

    // MARK: - UI Elements

    private var iconImageView: NSImageView!
    private var nameLabel: NSTextField!
    private var kindValueLabel: NSTextField!
    private var sizeValueLabel: NSTextField!
    private var locationValueLabel: NSTextField!
    private var createdValueLabel: NSTextField!
    private var modifiedValueLabel: NSTextField!
    private let tagField = NSTokenField()
    private var originalTags: [Tag] = []
    private let byteSummary = NSTextField(labelWithString: "")
    private let rightsMenus = (0..<3).map { _ in NSPopUpButton() }
    private var permissionLabel: NSTextField!

    // MARK: - Init

    public init(filePath: String) {
        self.filePath = filePath
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 342, height: min(730, (NSScreen.main?.visibleFrame.height ?? 800) - 60)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = (filePath as NSString).lastPathComponent
        window.center()
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: 280, height: 360)
        super.init(window: window)
        setupUI()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFolderIcon(_:)),
            name: ThumbnailManager.workspaceIconsChanged, object: nil)
        loadFileInfo(filePath: filePath)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Public API

    /// 更新内容并显示窗口
    public func showInfoWindow(filePath: String) {
        window?.makeFirstResponder(nil)
        self.filePath = filePath
        window?.title = (filePath as NSString).lastPathComponent
        loadFileInfo(filePath: filePath)
        // **W9-0.3**：统一离屏收口。
        if let win = window { MainWindowController.presentWindowRespectingTestMode(win) }
    }

    // MARK: - UI Setup

    private let preview = NSImageView()
    private let summary = NSTextField(labelWithString: "")
    private let suffix = NSButton(checkboxWithTitle: "隐藏扩展名", target: nil, action: nil)
    private let locked = NSButton(checkboxWithTitle: "已锁定", target: nil, action: nil)
    private let fileName = NSTextField()
    private let comment = NSTextField()
    private let accountNames = (0..<3).map { _ in NSTextField(labelWithString: "") }
    private lazy var accessRows: [NSView] = zip(accountNames, rightsMenus).map { name, rights in
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.font = .systemFont(ofSize: 12)
        rights.font = .systemFont(ofSize: 12)
        rights.controlSize = .small
        rights.addItems(withTitles: ["无访问权限", "只写", "只读", "读写"])
        rights.target = self
        rights.action = #selector(changeRights(_:))
        rights.widthAnchor.constraint(equalToConstant: 104).isActive = true
        return NSStackView(views: [name, rights])
    }
    private let accessed = NSTextField(labelWithString: "")
    private let opener = NSPopUpButton()
    private var openSection: NSStackView?
    private var updates: [NSButton: NSStackView] = [:]

    private func refreshRights(_ attrs: [FileAttributeKey: Any]) {
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue
        let own = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        let names = [attrs[.ownerAccountName] as? String ?? "所有者", attrs[.groupOwnerAccountName] as? String ?? "群组", "everyone"]
        for i in 0..<3 {
            accountNames[i].stringValue = names[i]
            let menu = rightsMenus[i]
            menu.isEnabled = mode != nil && own && (attrs[.type] as? FileAttributeType) != .typeSymbolicLink
            menu.selectItem(at: mode.map { ($0 >> (7 - 3 * i)) & 3 } ?? -1)
            menu.toolTip = "仅修改该项目的读写权限，保留执行位"
        }
    }

    @objc private func changeRights(_ menu: NSPopUpButton) {
        guard let index = rightsMenus.firstIndex(of: menu), menu.indexOfSelectedItem >= 0 else { return }
        let fm = FileManager.default
        do {
            let attrs = try fm.attributesOfItem(atPath: filePath)
            guard let old = (attrs[.posixPermissions] as? NSNumber)?.intValue,
                  (attrs[.type] as? FileAttributeType) != .typeSymbolicLink else { return }
            let shift = 7 - index * 3
            let next = (old & ~(3 << shift)) | (menu.indexOfSelectedItem << shift)
            try fm.setAttributes([.posixPermissions: next], ofItemAtPath: filePath)
        } catch { window?.presentError(error) }
        refreshRights((try? fm.attributesOfItem(atPath: filePath)) ?? [:])
        permissionLabel.stringValue = permissionString(for: filePath)
    }

    private func refreshTags() {
        originalTags = TagBridge.shared.getTags(path: filePath)
        tagField.objectValue = originalTags.map { $0.name }
    }

    @objc private func saveTags() {
        guard let names = tagField.objectValue as? [String] else { return }
        var seen = Set<String>()
        let normalized = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard normalized != originalTags.map({ $0.name }) else { return }
        let bridge = TagBridge.shared
        bridge.invalidateCache(path: filePath)
        let current = bridge.getTags(path: filePath)
        let removed = Set(originalTags.map { $0.name }).subtracting(normalized)
        var next = current.filter { !removed.contains($0.name) }
        for name in normalized where !next.contains(where: { $0.name == name }) {
            next.append(TagLibraryStore.shared.tag(named: name) ?? Tag(name: name, colorIndex: .none))
        }
        if !bridge.setTags(next, path: filePath) { NSSound.beep() }
        refreshTags()
    }

    @objc private func copyParentPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((filePath as NSString).deletingLastPathComponent, forType: .string)
    }

    @objc private func toggle(_ sender: NSButton) {
        guard let body = updates[sender] else { return }
        body.isHidden.toggle()
        sender.image = FFIcon.template(body.isHidden ? .chevronRight : .chevronDown, size: 10)
    }

    @objc private func applyAttribute(_ sender: NSButton) {
        let key: FileAttributeKey = sender === suffix ? .extensionHidden : .immutable
        do {
            try FileManager.default.setAttributes([key: sender.state == .on], ofItemAtPath: filePath)
        } catch {
            sender.state = sender.state == .on ? .off : .on
            window?.presentError(error)
        }
    }

    @objc private func saveComment() {
        guard FFFinderCommentStore.write(path: filePath, comment: comment.stringValue) else {
            NSSound.beep()
            comment.stringValue = FFFinderCommentStore.read(path: filePath) ?? ""
            return
        }
        FFFinderCommentCache.shared.setComment(comment.stringValue, for: filePath)
    }

    @objc private func renameItem() {
        let name = fileName.stringValue
        let url = URL(fileURLWithPath: filePath)
        guard name != url.lastPathComponent else { return }
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), name != ".", name != "..",
              url.path != "/" else {
            fileName.stringValue = url.lastPathComponent
            NSSound.beep()
            return
        }
        if (name as NSString).pathExtension != url.pathExtension,
           (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            fileName.stringValue = url.lastPathComponent
            FFGlassDialogPresenter.shared.presentConfirm(
                title: "更改文件扩展名？", message: "改为“\(name)”可能影响此文件的打开方式。",
                confirmTitle: "更改扩展名", cancelTitle: "保留原名") { [weak self] confirmed in
                guard confirmed, let self, self.filePath == url.path else { return }
                self.commitRename(url, name: name)
            }
            return
        }
        commitRename(url, name: name)
    }

    private func commitRename(_ url: URL, name: String) {
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            showInfoWindow(filePath: destination.path)
        } catch {
            fileName.stringValue = url.lastPathComponent
            window?.presentError(error)
        }
    }

    @objc private func chooseApplication() {
        if let app = opener.selectedItem?.representedObject as? URL {
            assignApplication(app)
            return
        }
        guard let window else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        picker.prompt = "选择"
        let path = filePath
        picker.beginSheetModal(for: window) { [weak self] result in
            guard let self, self.filePath == path else { return }
            if result == .OK, let app = picker.url { self.assignApplication(app) }
            else { self.updateApplications() }
        }
    }

    @objc private func changeAllApplications() {
        guard let app = opener.selectedItem?.representedObject as? URL else { return }
        let file = URL(fileURLWithPath: filePath)
        FFGlassDialogPresenter.shared.presentConfirm(title: "更改同类文件的默认应用？",
            message: "所有同类型文件都将使用“\(app.deletingPathExtension().lastPathComponent)”打开。",
            confirmTitle: "全部更改") { [weak self] confirmed in
            guard confirmed, self?.filePath == file.path else { return }
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenContentTypeOfFileAt: file) { error in
                if let error { DispatchQueue.main.async { self?.window?.presentError(error) } }
            }
        }
    }

    private func assignApplication(_ url: URL) {
        let path = filePath
        NSWorkspace.shared.setDefaultApplication(at: url, toOpenFileAt: URL(fileURLWithPath: path)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.filePath == path else { return }
                if let error { self.window?.presentError(error) }
                self.updateApplications()
            }
        }
    }

    private func updateApplications() {
        let url = URL(fileURLWithPath: filePath)
        let current = NSWorkspace.shared.urlForApplication(toOpen: url)
        opener.removeAllItems()
        for app in NSWorkspace.shared.urlsForApplications(toOpen: url) {
            let title = app.deletingPathExtension().lastPathComponent
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = app
            opener.menu?.addItem(item)
            if app == current { opener.select(item) }
        }
        opener.menu?.addItem(.separator())
        opener.addItem(withTitle: "其他…")
    }

    private func setupUI() {
        guard let window, let content = window.contentView else { return }
        window.isOpaque = false
        window.backgroundColor = .clear
        let surface = NSHostingView(rootView: FFInfoSurface())
        surface.frame = content.bounds
        surface.autoresizingMask = [.width, .height]
        content.addSubview(surface)
        let scroll = NSScrollView(frame: window.contentLayoutRect)
        scroll.contentView = FFInfoClipView(frame: scroll.contentView.frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10)
        ])
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 12, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor)
        ])
        func add(_ v: NSView) {
            stack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
        }
        @discardableResult func section(_ title: String, _ rows: [NSView], expanded: Bool = false) -> NSStackView {
            let container = NSStackView()
            container.orientation = .vertical
            container.alignment = .leading
            container.spacing = 5
            container.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 3, right: 6)
            let divider = NSBox()
            divider.boxType = .separator
            divider.alphaValue = 0.55
            container.addArrangedSubview(divider)
            divider.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -12).isActive = true
            let disclosure = NSButton(title: title, target: self, action: #selector(toggle(_:)))
            disclosure.setButtonType(.momentaryChange)
            disclosure.bezelStyle = .inline
            disclosure.isBordered = false
            disclosure.image = FFIcon.template(expanded ? .chevronDown : .chevronRight, size: 10)
            disclosure.imagePosition = .imageLeading
            disclosure.contentTintColor = .labelColor
            disclosure.font = .systemFont(ofSize: 12, weight: .semibold)
            container.addArrangedSubview(disclosure)
            let body = NSStackView(views: rows)
            body.orientation = .vertical
            body.alignment = .leading
            body.spacing = 3
            container.addArrangedSubview(body)
            body.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -12).isActive = true
            for row in rows where !(row is NSButton) {
                row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            }
            updates[disclosure] = body
            body.isHidden = !expanded
            add(container)
            return container
        }
        iconImageView = NSImageView()
        iconImageView.imageScaling = .scaleProportionallyUpOrDown
        iconImageView.widthAnchor.constraint(equalToConstant: 34).isActive = true
        iconImageView.heightAnchor.constraint(equalToConstant: 34).isActive = true
        nameLabel = makeValueLabel()
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor
        let names = NSStackView(views: [nameLabel, summary])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 2
        byteSummary.font = .systemFont(ofSize: 12, weight: .medium)
        byteSummary.setContentCompressionResistancePriority(.required, for: .horizontal)
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let head = NSStackView(views: [iconImageView, names, byteSummary])
        let gap = NSView()
        gap.setContentHuggingPriority(.defaultLow, for: .horizontal)
        head.insertArrangedSubview(gap, at: 2)
        head.spacing = 7
        head.alignment = .top
        head.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        add(head)
        tagField.placeholderString = "添加标签…"
        tagField.tokenizingCharacterSet = CharacterSet(charactersIn: ",，\n")
        tagField.delegate = self
        tagField.target = self
        tagField.action = #selector(saveTags)
        tagField.cell?.sendsActionOnEndEditing = true
        tagField.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        add(tagField)
        kindValueLabel = makeValueLabel()
        sizeValueLabel = makeValueLabel()
        locationValueLabel = makeValueLabel()
        createdValueLabel = makeValueLabel()
        modifiedValueLabel = makeValueLabel()
        permissionLabel = makeValueLabel()
        for field in [kindValueLabel,sizeValueLabel,locationValueLabel,createdValueLabel,modifiedValueLabel].compactMap({ $0 }) {
            field.isSelectable = true
        }
        for value in [sizeValueLabel, locationValueLabel].compactMap({ $0 }) {
            value.maximumNumberOfLines = 0
            value.cell?.wraps = true
            value.lineBreakMode = .byWordWrapping
        }
        for button in [suffix,locked] { button.target = self; button.action = #selector(applyAttribute(_:)) }
        section("通用", [makeInfoRow(title: "种类：", valueView: kindValueLabel),
                       makeInfoRow(title: "大小：", valueView: sizeValueLabel),
                       makeInfoRow(title: "位置：", valueView: locationValueLabel),
                       makeInfoRow(title: "创建日期：", valueView: createdValueLabel),
                       makeInfoRow(title: "修改日期：", valueView: modifiedValueLabel), makeInfoRow(title: "", valueView: locked)], expanded: true)
        section("更多信息", [makeInfoRow(title: "上次打开：", valueView: accessed)], expanded: true)
        fileName.target = self
        fileName.action = #selector(renameItem)
        fileName.toolTip = "按回车修改名称，更改扩展名时会请求确认"
        fileName.cell?.sendsActionOnEndEditing = true
        section("名称与扩展名", [fileName, suffix], expanded: true)
        comment.placeholderString = "添加注释…"
        comment.target = self
        comment.action = #selector(saveComment)
        comment.cell?.sendsActionOnEndEditing = true
        comment.cell?.wraps = true
        comment.heightAnchor.constraint(equalToConstant: 44).isActive = true
        section("注释", [comment], expanded: true)
        opener.target = self
        opener.action = #selector(chooseApplication)
        let changeAll = NSButton(title: "全部更改…", target: self, action: #selector(changeAllApplications))
        changeAll.controlSize = .small
        changeAll.bezelStyle = .rounded
        openSection = section("打开方式", [opener, changeAll])
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.heightAnchor.constraint(equalToConstant: FFInfoWindowMetrics.iconPointSize).isActive = true
        section("预览", [preview], expanded: true)
        permissionLabel.textColor = .secondaryLabelColor
        section("共享与权限", [permissionLabel] + accessRows, expanded: false)
        window.initialFirstResponder = scroll
    }

    private func makeValueLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = FFDesign.Text.caption
        label.textColor = NSColor.labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.cell?.truncatesLastVisibleLine = true
        label.cell?.wraps = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    /// 创建一行元信息：标题（固定宽度右对齐）+ 值视图（占满剩余宽度）
    private func makeInfoRow(title: String, valueView: NSView) -> NSStackView {
        let titleLabel = NSTextField(labelWithString: title.replacingOccurrences(of: "：", with: ""))
        titleLabel.font = FFDesign.Text.caption
        titleLabel.textColor = NSColor.secondaryLabelColor
        titleLabel.alignment = .right
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.cell?.wraps = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.widthAnchor.constraint(equalToConstant: 54).isActive = true

        valueView.translatesAutoresizingMaskIntoConstraints = false
        valueView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        valueView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [titleLabel, valueView])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    // MARK: - Load File Info

    private var showingDirectory = false
    private var artworkRevision = 0

    @objc private func refreshFolderIcon(_ note: Notification) {
        guard showingDirectory, window?.isVisible == true else { return }
        if let path = note.userInfo?["path"] as? String, path != filePath { return }
        loadArtwork(for: filePath)
    }

    private func loadArtwork(for path: String) {
        artworkRevision &+= 1
        let revision = artworkRevision
        let side = FFInfoWindowMetrics.iconPointSize
        let apply: (NSImage?) -> Void = { [weak self] image in
            guard let self, self.artworkRevision == revision, self.filePath == path, let image else { return }
            // 同一份内容探测结果，标题栏按列表的小尺寸规则简化夹层。
            let insert = FFIcon.insert(of: image)
            let proxy = insert.map { FFIcon.directoryArtwork(folder: true, side: 16, insert: $0, decoration: FFIcon.decoration(of: image)) }
                ?? (image.copy() as? NSImage)
            proxy?.size = NSSize(width: 16, height: 16)
            self.window?.standardWindowButton(.documentIconButton)?.image = proxy
            guard self.showingDirectory || self.preview.image == nil else { return }
            self.iconImageView.image = insert.map { FFIcon.directoryArtwork(folder: true, side: 34, insert: $0, decoration: FFIcon.decoration(of: image)) } ?? image
            self.preview.image = image
        }
        let manager = ThumbnailManager.shared
        if let hit = manager.cachedWorkspaceIcon(for: path, pointSize: side, directoryCard: true) {
            apply(hit)
        } else {
            manager.fetchWorkspaceIcon(for: path, pointSize: side, directoryCard: true, completion: apply)
        }
    }

    private func loadFileInfo(filePath: String) {
        let fm = FileManager.default
        window?.representedURL = URL(fileURLWithPath: filePath)
        window?.title = "“" + (filePath as NSString).lastPathComponent + "”的简介"
        window?.makeFirstResponder(nil)
        preview.image = nil
        iconImageView.image = nil
        iconImageView.image = FFDockPlaceholderIcon.image(pointSize: FFInfoWindowMetrics.iconPointSize)
        // 2. 文件名
        nameLabel.stringValue = (filePath as NSString).lastPathComponent

        // 3. 是否为文件夹
        var isDir: ObjCBool = false
        let fileExists = fm.fileExists(atPath: filePath, isDirectory: &isDir)
        let isDirectory = fileExists && isDir.boolValue
        showingDirectory = isDirectory
        loadArtwork(for: filePath)

        let url = URL(fileURLWithPath: filePath)
        fileName.stringValue = url.lastPathComponent
        suffix.isEnabled = !isDirectory && !url.pathExtension.isEmpty
        openSection?.isHidden = isDirectory
        if !isDirectory {
            updateApplications()
            ThumbnailManager.shared.generateThumbnail(path: filePath, size: CGSize(width: 320,height: 320)) { [weak self] image in
                guard let self, self.filePath == filePath, let image else { return }
                self.preview.image = image
                self.iconImageView.image = image
            }
        }
        accessed.stringValue = (try? url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate).map { FFFormat.date($0) } ?? "—"
        comment.stringValue = FFFinderCommentStore.read(path: filePath) ?? ""
        summary.stringValue = "—"
        let attributes = (try? fm.attributesOfItem(atPath: filePath)) ?? [:]
        refreshRights(attributes)
        locked.state = (attributes[.immutable] as? Bool) == true ? .on : .off
        suffix.state = (attributes[.extensionHidden] as? Bool) == true ? .on : .off
        byteSummary.stringValue = isDirectory ? "计算中…" : "—"

        // 4. 种类
        kindValueLabel.stringValue = kindString(for: filePath, isDirectory: isDirectory)

        // 5. 位置（目录完整路径，tooltip 显示完整路径）
        let dir = (filePath as NSString).deletingLastPathComponent
        locationValueLabel.stringValue = fm.componentsToDisplay(forPath: dir)?.joined(separator: " › ") ?? dir
        locationValueLabel.toolTip = dir
        let menu = NSMenu()
        let copy = menu.addItem(withTitle: "复制所在目录路径", action: #selector(copyParentPath), keyEquivalent: "")
        copy.target = self
        locationValueLabel.menu = menu

        // 6. 元信息（大小、日期）
        if let attrs = try? fm.attributesOfItem(atPath: filePath) {
            if let created = attrs[.creationDate] as? Date {
                createdValueLabel.stringValue = FFFormat.date(created)
            } else {
                createdValueLabel.stringValue = "—"
            }

            if let modified = attrs[.modificationDate] as? Date {
                modifiedValueLabel.stringValue = FFFormat.date(modified)
            } else {
                modifiedValueLabel.stringValue = "—"
            }

            // 大小：文件直接显示，文件夹异步计算
            if isDirectory {
                sizeValueLabel.stringValue = "计算中…"
                calculateDirectorySizeAsync(at: filePath)
            } else if let size = attrs[.size] as? NSNumber {
                byteSummary.stringValue = Self.formatFileSize(size.int64Value)
                let allocated = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize
                sizeValueLabel.stringValue = Self.preciseSize(size.int64Value, allocated: allocated.map(Int64.init))
            } else {
                sizeValueLabel.stringValue = "—"
            }
        } else {
            sizeValueLabel.stringValue = "—"
            createdValueLabel.stringValue = "—"
            modifiedValueLabel.stringValue = "—"
        }

        summary.stringValue = "修改时间  " + modifiedValueLabel.stringValue
        // 7. 权限
        permissionLabel.stringValue = permissionString(for: filePath)

        // 8. 标签
        refreshTags()
    }

    private static func preciseSize(_ bytes: Int64, allocated: Int64?) -> String {
        let exact = NumberFormatter.localizedString(from: NSNumber(value: bytes), number: .decimal) + " 字节"
        return exact + (allocated.map { "（磁盘上 " + formatFileSize($0) + "）" } ?? "")
    }

    /// 异步计算文件夹大小与项目数，主线程更新 UI
    private func calculateDirectorySizeAsync(at path: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (size, allocated) = FileInfoWindowController.directorySize(at: path)
            let count = FileInfoWindowController.directoryItemCount(at: path)
            let sizeString = FileInfoWindowController.formatFileSize(size)
            let display = Self.preciseSize(size, allocated: allocated) + "，共 \(count) 项"
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // 仅当仍指向同一路径时更新，避免竞态
                if path == self.filePath {
                    self.sizeValueLabel.stringValue = display
                    self.byteSummary.stringValue = sizeString
                }
            }
        }
    }

    // MARK: - Helpers

    /// 递归计算目录总大小（字节）
    private static func directorySize(at path: String) -> (Int64, Int64?) {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .totalFileAllocatedSizeKey],
            options: []
        ) else { return (0, nil) }

        var allocated: Int64? = 0
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey, .totalFileAllocatedSizeKey]
            ) else { continue }
            if values.isRegularFile == true, let size = values.fileSize {
                total += Int64(size)
                if let value = values.totalFileAllocatedSize { allocated? += Int64(value) } else { allocated = nil }
            }
        }
        return (total, allocated)
    }

    /// 顶层子项数量
    private static func directoryItemCount(at path: String) -> Int {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            return 0
        }
        return contents.count
    }

    /// 格式化字节大小：小于 1 KB 保留字节，走全站同一份 `FFFormat`（R4-01）
    static func formatFileSize(_ bytes: Int64) -> String {
        FFFormat.fileSize(bytes < 0 ? 0 : UInt64(bytes))
    }

    /// 文件种类描述
    private func kindString(for path: String, isDirectory: Bool) -> String {
        if isDirectory {
            return "文件夹"
        }
        let ext = (path as NSString).pathExtension
        if !ext.isEmpty {
            if let type = UTType(filenameExtension: ext),
               let desc = type.localizedDescription {
                return desc
            }
            return "\(ext.uppercased()) 文件"
        }
        return "文件"
    }

    /// 当前用户对该文件的访问权限描述
    private func permissionString(for path: String) -> String {
        let fm = FileManager.default
        let readable = fm.isReadableFile(atPath: path)
        let writable = fm.isWritableFile(atPath: path)
        if readable && writable {
            return "您拥有：读写"
        } else if readable {
            return "您拥有：只读"
        } else if writable {
            return "您拥有：只写"
        } else {
            return "您拥有：无访问权限"
        }
    }
}

extension FileInfoWindowController: NSTokenFieldDelegate {
    public func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String,
                           indexOfToken tokenIndex: Int, indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        TagLibraryStore.shared.tags.map { $0.name }.filter { $0.localizedCaseInsensitiveContains(substring) }
    }
}
