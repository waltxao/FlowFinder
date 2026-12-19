import Foundation

/// Spotlight 全局搜索桥接
public final class SpotlightBridge {
    public static let shared = SpotlightBridge()

    private var query: NSMetadataQuery?
    private var resultHandler: (([FFSearchResult]) -> Void)?

    init() {}
    deinit { cancel() }

    /// 启动 Spotlight 搜索
    /// - Parameters:
    ///   - query: 搜索关键词
    ///   - scopes: 搜索范围（如 [NSMetadataQueryUserHomeScope]）
    ///   - resultHandler: 结果回调（主线程）
    public func search(
        query: String,
        scopes: [String] = [NSMetadataQueryUserHomeScope],
        resultHandler: @escaping ([FFSearchResult]) -> Void
    ) {
        cancel()

        self.resultHandler = resultHandler
        let metadataQuery = NSMetadataQuery()
        metadataQuery.searchScopes = scopes
        // P2-6：LIKE[cd] 的 %@ 需要自己带通配符 —— 旧实现传裸 query，Spotlight 只匹配
        // 显示名与关键词「完全相等」的文件，关键词搜索几乎永远无结果。补成 *query* 子串匹配。
        metadataQuery.predicate = NSPredicate(format: "kMDItemDisplayName LIKE[cd] %@", "*\(query)*")
        metadataQuery.notificationBatchingInterval = 0.5

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidUpdate(_:)),
            name: .NSMetadataQueryDidFinishGathering, object: metadataQuery)

        self.query = metadataQuery
        if !metadataQuery.start() {
            cancel()
            resultHandler([])
        }
    }

    /// 取消搜索
    public func cancel() {
        if let query = query {
            query.stop()
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
            self.query = nil
        }
        resultHandler = nil
    }

    @objc private func queryDidUpdate(_ notification: Notification) {
        // P2-6：只处理「当前这次」查询的完成通知。旧查询在 cancel()/新 search() 之后
        // 仍可能投递迟到的完成通知，若继续处理会把旧结果写进新搜索的状态。
        guard let query = notification.object as? NSMetadataQuery, query === self.query else { return }

        var results: [FFSearchResult] = []
        query.disableUpdates()

        for i in 0..<query.resultCount {
            let item = query.result(at: i) as? NSMetadataItem
            guard let item = item else { continue }

            let path = item.value(forAttribute: "kMDItemPath") as? String ?? ""
            let name = item.value(forAttribute: "kMDItemDisplayName") as? String ?? ""
            let size = (item.value(forAttribute: "kMDItemFSSize") as? NSNumber)?.uint64Value ?? 0
            let modified = (item.value(forAttribute: "kMDItemFSContentChangeDate") as? Date)?.timeIntervalSince1970 ?? 0
            let isDir = (item.value(forAttribute: "kMDItemContentType") as? String) == "public.folder"

            results.append(FFSearchResult(
                path: path,
                name: name,
                size: size,
                modified: Int64(modified),
                isDir: isDir
            ))
        }

        query.enableUpdates()
        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        self.query = nil

        let completion = resultHandler
        resultHandler = nil
        completion?(results)
    }
}
