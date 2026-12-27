import AppKit

/// Finder metadata is version dependent. Never replace arbitrary artwork or unknown schemas.
enum FFFolderCustomization {
    static func about() {
        FFGlassDialogHost.presentAlert(title: "关于访达同步", message: "文件和文件夹上的标签会与访达双向同步。选择文件夹颜色会添加对应标签，并保留其他标签。实际着色取决于访达设置。\n\n在 macOS 26 及以上版本，Emoji 和符号会写入文件夹。恢复默认图标会保留标签和颜色。自定义整图不会被覆盖。\n\n如果磁盘只读或不支持自定义图标，改动将无法保存。本次添加的标签可能在退出 FlowFinder 后消失。")
    }

    // Finder glyph values, not control icons.
    static let emojiChoices = ["😊","🥳","🎨","📚","🎬","💼","🚀","🏡"]
    static let queue = DispatchQueue(label: "FlowFinder.folderAppearance", qos: .userInitiated)
    static let glyphKey = "com.apple.icon.folder#S"
    static let infoKey = "com.apple.FinderInfo"
    enum Edit {
        case emoji(String), symbol(String), reset, color(String, TagColor)
    }
    enum Failure: LocalizedError {
        case protected, invalid, changed, rollback
        var errorDescription: String? {
            switch self {
            case .protected: return "无法更改这个文件夹的图标。请检查所在位置是否可写，或是否已经使用自定义图片。"
            case .invalid: return "请输入一个 Emoji 或有效的 SF Symbols 名称。"
            case .changed: return "文件夹信息已发生变化，请重新打开菜单。"
            case .rollback: return "未能还原全部属性，请检查文件夹的图标和标签。"
            }
        }
    }

    static func apply(_ edit: Edit, to url: URL, beforeCommit: () throws -> Void = {}) throws {
        guard #available(macOS 26, *), url.isFileURL else { throw Failure.protected }
        let values = try url.resourceValues(forKeys: [.isVolumeKey, .isPackageKey, .isSymbolicLinkKey, .isDirectoryKey])
        guard values.isDirectory == true, values.isVolume == false, values.isPackage == false,
              values.isSymbolicLink == false else { throw Failure.protected }
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var statBuffer = stat()
        guard fstatat(fd, "Icon\r", &statBuffer, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT else {
            throw Failure.protected
        }
        func read(_ key: String) throws -> Data? {
            let length = fgetxattr(fd, key, nil, 0, 0, 0)
            if length < 0 && errno == ENOATTR { return nil }
            guard length > 0, length <= 65536 else { throw Failure.protected }
            var data = Data(count: length)
            let count = data.withUnsafeMutableBytes { fgetxattr(fd, key, $0.baseAddress, length, 0, 0) }
            guard count == length else { throw Failure.changed }
            return data
        }
        func replace(_ key: String, from old: Data?, to new: Data?) throws {
            guard try read(key) == old else { throw Failure.changed }
            let status: Int32
            if let data = new {
                status = data.withUnsafeBytes {
                    fsetxattr(fd, key, $0.baseAddress, $0.count, 0, old == nil ? XATTR_CREATE : XATTR_REPLACE)
                }
            } else {
                status = fremovexattr(fd, key, 0)
            }
            if status != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        let original = try read(infoKey)
        var flags = original ?? Data(count: 32)
        guard flags.count == 32 else { throw Failure.protected }
        let glyph = try read(glyphKey)
        if let glyph {
            guard glyph.count <= 1024, flags[8] & 4 != 0,
                  let fields = try? JSONDecoder().decode([String:String].self, from: glyph),
                  fields.count == 1, FFIcon.FolderDecoration.Glyph.decode(glyph) != nil else { throw Failure.protected }
        } else if flags[8] & 4 != 0 { throw Failure.protected }

        var key = glyphKey
        var next: Data?
        var previous = glyph
        switch edit {
        case .reset:
            guard glyph != nil else { return }
            flags[8] &= ~4
        case .emoji(let text):
            guard text.count == 1, text.utf8.count <= 128,
                  text.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3 }) &&
                  text.unicodeScalars.contains(where: { $0.properties.isEmoji }) else { throw Failure.invalid }
            next = try JSONEncoder().encode(["emoji": text])
            flags[8] |= 4
        case .symbol(let name):
            guard name.utf8.count <= 128, FFIcon.finderFolderSymbol(name) != nil else { throw Failure.invalid }
            next = try JSONEncoder().encode(["sym": name])
            flags[8] |= 4
        case .color(let name, let color):
            guard color != .none, !name.isEmpty, !name.contains("\n") else { throw Failure.invalid }
            key = NativeTagIO.nativeName
            previous = try read(key)
            var tags = [String]()
            if let previous {
                guard let list = try PropertyListSerialization.propertyList(from: previous, format: nil) as? [String] else {
                    throw Failure.protected
                }
                tags = list
            }
            let entry = "\(name)\n\(color.rawValue)"
            if tags.contains(where: { $0.components(separatedBy: "\n").first == name && $0 != entry }) {
                throw Failure.protected
            }
            guard !TagService.shared.isSessionOnly(path: url.path) else { throw Failure.protected }
            tags.removeAll { $0 == entry }
            tags.insert(entry, at: 0)
            next = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
            flags[9] = (flags[9] & 0xf1) | UInt8(color.rawValue << 1)
        }
        let target = flags.allSatisfy { $0 == 0 } ? nil : flags
        guard previous != next || original != target else { return }
        if previous != next { try replace(key, from: previous, to: next) }
        var committed = false
        do {
            try beforeCommit()
            guard try read(infoKey) == original, try read(key) == next else { throw Failure.changed }
            if original != target {
                try replace(infoKey, from: original, to: target)
                committed = true
            }
            guard try read(key) == next, try read(infoKey) == target else { throw Failure.changed }
        } catch {
            do {
                if committed { try replace(infoKey, from: target, to: original) }
                if previous != next { try replace(key, from: next, to: previous) }
            } catch { throw Failure.rollback }
            throw error
        }
    }
}
