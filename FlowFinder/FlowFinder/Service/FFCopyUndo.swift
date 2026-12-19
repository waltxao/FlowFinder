import Foundation
import Darwin

/// A path alone is not proof that the directory belongs to this undo action.
final class FFCreatedFolder {
    let path: String
    private var identity: Identity?
    private struct Identity: Equatable {
        let device: UInt64
        let inode: UInt64
        let created: Date?

        init?(_ path: String) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeDirectory,
                  let device = attributes[.systemNumber] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
            self.device = device.uint64Value
            self.inode = inode.uint64Value
            created = attributes[.creationDate] as? Date
        }
    }

    init(path: String) throws {
        self.path = path
        try create()
    }

    private func create() throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        identity = Identity(path)
    }

    func replay(_ moves: FFMoveReplay, undo: Bool) -> [String] {
        if !undo && identity == nil {
            do { try create() }
            catch { return ["无法重建 \(path)：\(error.localizedDescription)"] }
        }
        guard let original = identity, original == Identity(path) else {
            return ["文件夹已变更，未操作：\(path)"]
        }
        var errors = moves.perform(undo: undo)
        if undo && errors.isEmpty {
            // Atomic empty-only removal. Never enumerate-then-recursively-delete.
            if original == Identity(path), path.withCString({ Darwin.rmdir($0) }) == 0 {
                identity = nil
            } else {
                errors.append("文件夹非空或已变更，已保留：\(path)")
            }
        }
        return errors
    }
}

protocol FFFileReplay: AnyObject {
    func perform(undo: Bool) -> [String]
}

/// Accessed serially by the window undo/redo queue. Never replace a file created
/// after the original move. An unsuccessful undo must not become a redo.
final class FFMoveReplay: FFFileReplay {
    typealias Pair = (src: String, dst: String)
    private(set) var pairs: [Pair]

    init(_ pairs: [Pair]) { self.pairs = pairs }

    func perform(undo: Bool) -> [String] {
        var failures: [String] = []
        pairs = pairs.filter { pair in
            let from = undo ? pair.dst : pair.src
            let to = undo ? pair.src : pair.dst
            do {
                try FileManager.default.moveItem(atPath: from, toPath: to)
                return true
            } catch {
                failures.append("\(to)：\(error.localizedDescription)")
                return false
            }
        }
        return failures
    }
}

final class FFCopyReplay: FFFileReplay {
    private var pairs: [FFMoveReplay.Pair]
    private let receipts: FFCopyReceiptBox
    private let remover: FFTrashRestoring

    init(_ pairs: [FFMoveReplay.Pair], receipts: FFCopyReceiptBox,
         remover: FFTrashRestoring = FFTrashRestoreMover()) {
        self.pairs = pairs
        self.receipts = receipts
        self.remover = remover
    }

    func perform(undo: Bool) -> [String] {
        if undo {
            let result = FFCopyUndoBatch.undo(pairs: pairs, receipts: receipts.snapshot(), remover: remover)
            let undone = Set(result.trashed)
            pairs.removeAll { !undone.contains($0.dst) }
            return result.skipped + [result.failure].compactMap { $0 }
        }
        var failures: [String] = []
        pairs = pairs.filter { pair in
            do {
                // Never reuse the normal replacement path: the name may have been taken since undo.
                try FileManager.default.copyItem(atPath: pair.src, toPath: pair.dst)
                return true
            } catch {
                failures.append("\(pair.dst)：\(error.localizedDescription)")
                return false
            }
        }
        receipts.replace(withPaths: pairs.map(\.dst))
        return failures
    }
}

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

// MARK: - v0.8.1 Task 4.1 · 全链原子撤销

/// 可回滚的废纸篓：`trash` 返回文件在废纸篓中的落点，`restore` 按原路径搬回。
///
/// 与 `FFMovingToTrash` 分开是刻意的：单条撤销只需要「删掉」这个能力，
/// 而批量原子撤销在中途失败时要把已删的搬回来，多一个 `restore` 才能做到全有或全无。
protocol FFTrashRestoring {
    /// 移入废纸篓并返回落点 URL（用于回滚）。
    func trashReturningLocation(_ url: URL) throws -> URL
    /// 把废纸篓里的某项搬回原路径。
    func restore(from trashURL: URL, to original: URL) throws
}

struct FFTrashRestoreMover: FFTrashRestoring {
    func trashReturningLocation(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let resultingURL = resulting as URL? else {
            // `trashItem` 理论上总会回填落点；拿不到就无法回滚，按失败处理。
            throw NSError(domain: "FlowFinder.FFCopyUndo", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "移入废纸篓后拿不到落点，无法保证可回滚：\(url.path)"
            ])
        }
        return resultingURL
    }

    func restore(from trashURL: URL, to original: URL) throws {
        // 目标位置可能已被占用：交给 FileManager 报错，调用方据此把整体判为失败。
        try FileManager.default.moveItem(at: trashURL, to: original)
    }
}

/// 批量原子撤销的结果。
struct FFCopyUndoBatchResult: Equatable {
    /// 真正移入废纸篓（= 撤销成功）的目标。
    var trashed: [String] = []
    /// 已被改动 / 缺失因而跳过（不删）。
    var skipped: [String] = []
    /// 因中途失败而被回滚回原位的目标。
    var rolledBack: [String] = []
    /// 失败原因（nil = 全链成功）。
    var failure: String?

    /// 全有或全无：要么全撤销，要么什么都没变。
    var isAtomicSuccess: Bool { failure == nil && skipped.isEmpty }
}

/// 全链原子撤销（架构 §3.3「原子撤销日志」在复制链路上的落地）。
///
/// 与逐条 `FFCopyUndoPolicy.undo` 的差别：
/// 1. **先全量校验再动手**——任一条目标已被改动就不动它（跳过），绝不「删一半发现不对」；
/// 2. **中途失败即回滚**——第 N 条 trash 抛错时，把已经删掉的 1…N-1 条从废纸篓搬回原位；
/// 3. 结果把三类分开报：trashed / skipped / rolledBack，调用方能如实提示用户。
enum FFCopyUndoBatch {
    @discardableResult
    static func undo(pairs: [(src: String, dst: String)],
                     receipts: [String: FFCopyReceipt],
                     remover: FFTrashRestoring) -> FFCopyUndoBatchResult {
        var result = FFCopyUndoBatchResult()

        // ① 预检：没有凭证（复制失败）或目标已被改动的一律跳过，绝不盲删。
        var eligible: [(path: String, receipt: FFCopyReceipt)] = []
        for pair in pairs {
            guard let receipt = receipts[pair.dst] else {
                result.skipped.append(pair.dst)
                continue
            }
            if receipt.matchesCurrentFile() {
                eligible.append((pair.dst, receipt))
            } else {
                result.skipped.append(pair.dst)
            }
        }
        guard !eligible.isEmpty else { return result }

        // ② 逐条移入废纸篓，记下落点以便回滚。
        var done: [(original: String, trashURL: URL)] = []
        for item in eligible {
            do {
                let trashURL = try remover.trashReturningLocation(
                    URL(fileURLWithPath: item.receipt.destination.path))
                done.append((item.path, trashURL))
            } catch {
                result.failure = error.localizedDescription
                break
            }
        }

        guard result.failure == nil else {
            // ③ 回滚：把已经删掉的按逆序搬回去（后删的先回，减少路径冲突）。
            for entry in done.reversed() {
                do {
                    try remover.restore(from: entry.trashURL,
                                        to: URL(fileURLWithPath: entry.original))
                    result.rolledBack.append(entry.original)
                } catch {
                    // 回滚失败要留下痕迹：该条既不在 trashed 也不在 rolledBack 里，
                    // 调用方据此知道「这条现在在废纸篓里、得人工捞」。
                    FFDebug.log("[UNDO] 回滚失败: \(entry.original) \(error)")
                }
            }
            return result
        }

        result.trashed = done.map { $0.original }
        return result
    }
}
