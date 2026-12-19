import Foundation

/// Q04（2026-12-03 用户裁定·插件架构落地）：五个非 AI 官方内置插件声明。
///
/// 每个插件只有两件事要做：
/// - `activate`：把自己在搜索卡 / 起始页 / 卡头 / 侧栏的入口挂上去；
/// - `deactivate`：把挂上去的东西全部摘干净（幂等）。
///
/// 宿主侧的「显隐」不在这里做 —— 视图层收到 `ffPluginsDidChange` 后自己判断。
/// 这样插件层不需要知道窗口长什么样，也就不会因为窗口重建而漏挂/漏摘。
enum FFBuiltinPlugins {

    /// 单个内置插件的静态声明。
    struct Definition {
        let id: String
        let name: String
        let summary: String
        /// 挂载位的人话描述，直接上屏到插件中心。
        let mountHint: String
        let iconSymbol: String
        /// 取色 token（渲染层按 token 映射到设计系统色板）。
        let tintToken: String
    }

    // MARK: - 稳定 id（宿主显隐判断只认这几个常量，绝不写字面量）

    static let terminalID = FFSearchExtensionRegistry.BuiltinID.terminal
    static let dropStackID = FFSearchExtensionRegistry.BuiltinID.dropStack
    static let dedupID = FFSearchExtensionRegistry.BuiltinID.dedup
    static let folderSyncID = FFSearchExtensionRegistry.BuiltinID.folderSync
    static let tagRulesID = FFSearchExtensionRegistry.BuiltinID.tagRules

    /// 五个官方内置插件。顺序即插件中心展示顺序。
    ///
    /// 铁律：这里绝不能出现 AI 相关条目（本轮 AI 模块全面暂停）。
    static let definitions: [Definition] = [
        Definition(id: FFSearchExtensionRegistry.BuiltinID.terminal,
                   name: "内置终端",
                   summary: "在卡片底部抽屉里开一个终端，目录跟随当前卡片。",
                   mountHint: "卡片头 · 底部抽屉",
                   iconSymbol: "terminal",
                   tintToken: "teal"),
        Definition(id: FFSearchExtensionRegistry.BuiltinID.dropStack,
                   name: "中转暂存篮",
                   summary: "把多批文件先攒在侧栏底部，攒够了再一次性挪走或打包。",
                   mountHint: "侧栏底部",
                   iconSymbol: "tray.and.arrow.down",
                   tintToken: "indigo"),
        Definition(id: FFSearchExtensionRegistry.BuiltinID.dedup,
                   name: "重复文件查重",
                   summary: "按内容指纹找出重复文件，逐组确认后再删。",
                   mountHint: "工具卡 · 搜索筛选",
                   iconSymbol: "square.on.square",
                   tintToken: "orange"),
        Definition(id: FFSearchExtensionRegistry.BuiltinID.folderSync,
                   name: "双向目录同步",
                   summary: "对比两个目录的差异，按方向同步新增与修改。",
                   mountHint: "工具卡 · 顶栏入口",
                   iconSymbol: "arrow.left.arrow.right",
                   tintToken: "blue"),
        Definition(id: FFSearchExtensionRegistry.BuiltinID.tagRules,
                   name: "标签规则自动化",
                   summary: "按规则给文件自动打标签；手动标签不受影响，始终可用。",
                   mountHint: "工具卡 · 搜索筛选",
                   iconSymbol: "tag",
                   tintToken: "purple")
    ]

    /// 挂接缝。幂等：重复调用不会叠出重复筛选片。
    @MainActor
    static func activate(pluginID: String) {
        switch pluginID {
        case FFSearchExtensionRegistry.BuiltinID.dedup,
             FFSearchExtensionRegistry.BuiltinID.tagRules:
            FFSearchExtensionRegistry.shared.installBuiltinDefaults(only: pluginID)
        default:
            break
        }
    }

    /// 摘接缝。只摘自己挂的，绝不清空整张表。
    @MainActor
    static func deactivate(pluginID: String) {
        FFSearchExtensionRegistry.shared.unregisterAll(pluginID: pluginID)
    }
}
