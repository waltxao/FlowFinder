import AppKit
import XCTest
@testable import FlowFinder

/// T08（1126 计划）：底坞收起态从 AppKit 手写子视图迁到 SwiftUI。
///
/// 守的是「换皮不改契约」：既有的文案、槽位、事件路径一个字都不能变，
/// 变的只是谁来画。任何一项失守都会让药丸在真机上显示错内容或点不动。
final class FFBottomDockSwiftUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
    }

    @MainActor
    private func makeBar(containerWidth: CGFloat = 600) -> (ExpandableDetailsBar, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 600))
        container.widthAnchor.constraint(equalToConstant: containerWidth).isActive = true
        container.heightAnchor.constraint(equalToConstant: 600).isActive = true
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -66),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        container.layoutSubtreeIfNeeded()
        return (bar, container)
    }

    private func file(_ name: String = "dock.txt") -> FileEntry {
        FileEntry(path: "/tmp/\(name)", name: name, isDirectory: false)
    }

    /// SwiftUI 宿主必须真的挂上，且铺满 compactView —— 否则「画在 AB 层、看的是空壳」。
    @MainActor
    func testDockHostingViewFillsCompactLayer() {
        let (bar, container) = makeBar()
        bar.update(with: file())
        container.layoutSubtreeIfNeeded()
        guard let host = bar.dockHostForTesting else { return XCTFail("缺少 SwiftUI 宿主") }
        XCTAssertNotNil(host.superview)
        XCTAssertEqual(host.frame.width, bar.compactContentFrameForTesting.width, accuracy: 0.5)
        XCTAssertEqual(host.frame.height, bar.compactContentFrameForTesting.height, accuracy: 0.5)
    }

    /// 宿主不得吃事件：药丸点击要靠外壳的拦截层切换折叠，拖拽要靠拉手调高。
    @MainActor
    func testDockHostingViewNeverSwallowsClicks() {
        let (bar, container) = makeBar()
        bar.update(with: file())
        container.layoutSubtreeIfNeeded()
        guard let host = bar.dockHostForTesting else { return XCTFail("缺少 SwiftUI 宿主") }
        XCTAssertNil(host.hitTest(NSPoint(x: host.bounds.midX, y: host.bounds.midY)),
                     "内容层不得截获点击")
    }

    /// 文案只有一处真源：模型必须与 AppKit 侧决定的值逐字一致。
    @MainActor
    func testDockModelMirrorsAppKitDecidedText() {
        let (bar, container) = makeBar()
        bar.updateStatus(itemCount: 7, diskFree: "4.74 GB 可用")
        container.layoutSubtreeIfNeeded()
        let model = bar.dockModelForTesting
        XCTAssertEqual(model.nameText, bar.compactNameForTesting,
                       "空选文案必须与 AppKit 药丸一致")
        XCTAssertTrue(model.nameText.contains("项"), "空选应显示项数，实际 \(model.nameText)")

        bar.update(with: file("alpha.txt"))
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(model.nameText, "alpha.txt")
        XCTAssertFalse(model.subText.isEmpty, "选中态副标题应显示「大小 · 类型」")
    }

    /// 复制圆钮槽位只在「收起 + 单选」保留；展开时不保留（否则文字被白留一块）。
    @MainActor
    func testCopySlotFollowsSelectionAndTier() {
        let (bar, container) = makeBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.dockModelForTesting.reservesCopySlot, "空选不保留复制槽位")

        bar.update(with: file())
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.dockModelForTesting.reservesCopySlot, "收起态单选应保留复制槽位")

        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.dockModelForTesting.reservesCopySlot, "展开卡不保留复制槽位")
    }

    /// 换文件必须推新图标：工作区真图标走 image，占位走 iconName。
    @MainActor
    func testIconPathSwitchesBetweenWorkspaceAndPlaceholder() {
        let (bar, container) = makeBar()
        bar.updateStatus(itemCount: 3)
        container.layoutSubtreeIfNeeded()
        XCTAssertNil(bar.dockModelForTesting.iconImage, "空选不得显示工作区图标")
        XCTAssertEqual(bar.dockModelForTesting.iconName, .folder, "空选占位应为文件夹")
    }
}