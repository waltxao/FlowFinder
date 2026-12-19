import AppKit
import Foundation

/// 外置卷推出的统一错误分类（原始错误 → 可读中文提示）。
enum FFVolumeEjectError: Error, Equatable {
    case busy
    case permissionDenied
    case notMounted
    case unknown(String)

    var userMessage: String {
        switch self {
        case .busy:
            return "该卷正在被使用，请先关闭占用它的文件、终端或应用后再试。"
        case .permissionDenied:
            return "没有足够权限推出该卷，请检查访问权限后重试。"
        case .notMounted:
            return "该卷已不在挂载状态，可能已被推出。"
        case .unknown(let detail):
            return detail.isEmpty ? "推出卷时发生未知错误，请稍后重试。" : "推出失败：\(detail)"
        }
    }
}

/// 01 终局：外置卷推出的唯一服务（后台执行 + 主线程回调 + 卷刷新广播）。
final class FFVolumeEjectService {
    static let shared = FFVolumeEjectService()
    static let didEjectNotification = Notification.Name("FFVolumeEjectService.didEject")
    /// 单测注入（生产恒为 nil）。
    static var ejectOverrideForTesting: ((String, @escaping (Result<Void, FFVolumeEjectError>) -> Void) -> Void)?

    private let queue = DispatchQueue(label: "com.flowfinder.volume-eject", qos: .userInitiated)

    private init() {}

    /// 后台调用系统推出接口；完成后回主线程，并在成功时让容量缓存与卷刷新失效。
    func ejectVolume(atPath path: String,
                     completion: @escaping (Result<Void, FFVolumeEjectError>) -> Void) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            DispatchQueue.main.async { completion(.failure(.notMounted)) }
            return
        }
        if let override = Self.ejectOverrideForTesting {
            override(trimmed) { result in
                DispatchQueue.main.async { completion(result) }
            }
            return
        }
        queue.async {
            let url = URL(fileURLWithPath: trimmed, isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir) else {
                DispatchQueue.main.async { completion(.failure(.notMounted)) }
                return
            }
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                FFDiskSpaceProvider.invalidateAll()
                FFVolumeIdentity.invalidateAll()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Self.didEjectNotification,
                                                    object: nil,
                                                    userInfo: ["path": trimmed])
                    NotificationCenter.default.post(name: .fileSystemDidChange,
                                                    object: nil,
                                                    userInfo: ["path": trimmed])
                    completion(.success(()))
                }
            } catch {
                let mapped = Self.mapError(error)
                DispatchQueue.main.async { completion(.failure(mapped)) }
            }
        }
    }

    /// POSIX/AppKit 错误归类：EBUSY=16，EPERM=1/EACCES=13，ENOENT=2。
    static func mapError(_ error: Error) -> FFVolumeEjectError {
        let ns = error as NSError
        let lower = ns.localizedDescription.lowercased()
        if ns.code == 16 || ns.code == -47
            || lower.contains("busy") || lower.contains("in use")
            || lower.contains("占用") || lower.contains("osstatus error -47") {
            return .busy
        }
        if ns.code == 1 || ns.code == 13 || lower.contains("permission") || lower.contains("not permitted") || lower.contains("权限") {
            return .permissionDenied
        }
        if ns.code == 2 || lower.contains("not mounted") || lower.contains("no such file") || lower.contains("未挂载") {
            return .notMounted
        }
        return .unknown(ns.localizedDescription)
    }
}
