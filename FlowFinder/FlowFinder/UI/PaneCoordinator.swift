import Foundation

/// 面板状态协调器：持有面板的单一真值与活动面板焦点。
///
/// N03（2026-12-02 三栏容器池）：槽位 2（第三栏）只在卡片流接管且舞台放得下 3 张卡时
/// 才参与渲染，但它必须**始终存在**——PaneStore 是「已渲染状态」的记账对象，
/// 中途创建会让第一次 updatePaneUI 丢掉 previous 而误判成需要全量 reload。
/// 因此这里在 init 时一并建好：store(forSlot:) 是槽位版主入口，
/// store(for side:) 保留为二元薄包装（全仓 200+ 处 side == .left 不动）。
final class PaneCoordinator {

    let focus: WindowFocusModel
    let leftStore: PaneStore
    let rightStore: PaneStore
    /// 第三栏（槽位 2）。默认与右栏同一起始状态，接管后才被真正驱动。
    let thirdStore: PaneStore

    init(leftState: PaneState,
         rightState: PaneState,
         thirdState: PaneState? = nil,
         focus: WindowFocusModel = WindowFocusModel()) {
        self.focus = focus
        self.leftStore = PaneStore(initial: leftState)
        self.rightStore = PaneStore(initial: rightState)
        self.thirdStore = PaneStore(initial: thirdState ?? rightState)
    }

    var activePane: PaneSide {
        get { focus.activePane }
        set { focus.activate(newValue) }
    }

    func store(for side: PaneSide) -> PaneStore {
        side == .left ? leftStore : rightStore
    }

    /// 槽位版：0 = 左栏，1 = 右栏，2 = 第三栏（越界钳到第三栏）。
    func store(forSlot slot: Int) -> PaneStore {
        switch slot {
        case 0: return leftStore
        case 1: return rightStore
        default: return thirdStore
        }
    }
}
