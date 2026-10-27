import Foundation

protocol FFMovingToTrash {
    func trash(_ url: URL) throws
}

struct FFTrashMover: FFMovingToTrash {
    func trash(_ url: URL) throws {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
    }
}

struct FFCopyReceipt {
    let destination: URL
    let fileSize: UInt64
    let modified: Date
    let identifier: NSObject?
    /// 目录需要额外核对内容：目录自身的 size/mtime 在子项内容被修改时不变，
    /// 只比顶层字段会把「复制后编辑过里面文件」的目录整棵移入废纸篓。
    let isDirectory: Bool
    /// 凭证生成时刻（复制完成后的读取时间）。目录撤销时用它判断后代是否被改动。
    let capturedAt: Date

    static func read(_ url: URL) throws -> FFCopyReceipt {
        // URL 实例会缓存 resourceValues：对同一实例再次读取永远返回旧快照
        // （目标被修改/删除后仍是旧 size/mtime，等于没校验）。
        // 每次从路径重建新实例，保证读到的是此刻的文件状态。
        let fresh = URL(fileURLWithPath: url.path)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey,
                                         .fileResourceIdentifierKey, .isDirectoryKey]
        let v = try fresh.resourceValues(forKeys: keys)
        return FFCopyReceipt(
            // 保存用于读取的 fresh 实例，而不是可能带着旧 resourceValues 缓存的调用方 URL；
            // FFTrashMover 只取 path，行为不变。
            destination: fresh,
            fileSize: UInt64(v.fileSize ?? 0),
            modified: v.contentModificationDate ?? .distantPast,
            identifier: v.fileResourceIdentifier as? NSObject,
            isDirectory: v.isDirectory ?? false,
            capturedAt: Date())
    }

    /// 批量读取凭证：只为此刻确实存在的目标生成凭证。
    /// 复制失败 / 目标缺失 => 没有凭证 => 撤销时跳过，而不是盲删。
    static func readAll(paths: [String]) -> [String: FFCopyReceipt] {
        var receipts: [String: FFCopyReceipt] = [:]
        for path in paths {
            let url = URL(fileURLWithPath: path)
            if let receipt = try? read(url) { receipts[path] = receipt }
        }
        return receipts
    }

    func matchesCurrentFile() -> Bool {
        guard let now = try? Self.read(destination) else { return false }
        guard now.fileSize == fileSize, now.modified == modified,
              now.isDirectory == isDirectory else { return false }
        guard Self.identifiersMatch(identifier, now.identifier) else { return false }
        // 文件：顶层 size/mtime/身份一致即可。目录：子项编辑不会改目录自身的
        // size/mtime/身份，必须递归确认捕获后没有后代被改动。
        if isDirectory {
            return Self.directoryContentsUnchanged(at: destination, since: capturedAt)
        }
        return true
    }

    /// 目录内容是否仍与捕获时一致。
    ///
    /// 判定：任一后代（含子目录本身）的 mtime 晚于凭证捕获时刻即视为已改动。
    /// 子文件编辑会更新它自己的 mtime；新增/删除/改名会更新父目录的 mtime，
    /// 两者都在遍历范围内。读取或枚举出错一律返回 false（fail closed，宁可少删）。
    /// 若源文件本身带未来 mtime，撤销会保守跳过。
    static func directoryContentsUnchanged(at url: URL, since capturedAt: Date) -> Bool {
        // 1ms 容差只用于吸收时间戳表示误差；真实编辑远大于它。
        let cutoff = capturedAt.addingTimeInterval(0.001)
        var enumerationFailed = false
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: url.path),
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [],
            errorHandler: { _, _ in
                enumerationFailed = true
                return false
            }) else { return false }

        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = values.contentModificationDate else {
                return false
            }
            if modified > cutoff { return false }
        }
        return !enumerationFailed
    }

    /// 资源标识比较（fail closed）：任一侧有标识时必须双方相等；
    /// 只有双方都拿不到标识（部分网络卷）才退化为 size+mtime 判定。
    static func identifiersMatch(_ stored: NSObject?, _ current: NSObject?) -> Bool {
        if stored != nil || current != nil {
            return stored?.isEqual(current) ?? false
        }
        return true
    }
}

/// 一次复制操作的目标凭证集合。
/// 类语义是刻意选择：撤销闭包与重做共享同一容器，重做复制完成后就地刷新
/// （重做生成的是新文件，旧凭证必然失效）。内容只在
/// `MainWindowController.undoRedoQueue` 上被读取/替换，无需加锁。
final class FFCopyReceiptBox {
    private var receipts: [String: FFCopyReceipt]

    init(_ receipts: [String: FFCopyReceipt] = [:]) {
        self.receipts = receipts
    }

    func snapshot() -> [String: FFCopyReceipt] {
        receipts
    }

    /// 仅在 `MainWindowController.undoRedoQueue` 上调用：用刚复制成功的目标重建凭证。
    func replace(withPaths paths: [String]) {
        receipts = FFCopyReceipt.readAll(paths: paths)
    }
}

/// 复制凭证的捕获门槛。
/// 只有整批复制全部成功才捕获凭证：批量接口只返回成功计数，无法逐项得知哪些目标
/// 真的被写入；部分失败时（"替换"冲突下失败的目标仍是用户原有文件）按存在性捕获
/// 会让 ⌘Z 把用户原有文件移入废纸篓。捕获不到凭证 => 撤销跳过，宁可少删。
enum FFCopyCaptureGate {
    static func shouldCapture(success: Int, total: Int) -> Bool {
        total > 0 && success == total
    }
}

enum FFCopyUndoPolicy {
    /// 只有目标仍是复制时那一份文件才移到废纸篓；被覆盖/替换则跳过。
    @discardableResult
    static func undo(_ receipt: FFCopyReceipt, remover: FFMovingToTrash) throws -> Bool {
        guard receipt.matchesCurrentFile() else { return false }
        try remover.trash(receipt.destination)
        return true
    }
}
