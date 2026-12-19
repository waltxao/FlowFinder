import SwiftUI
import AppKit

/// Wave 1 · 窗口级底坞的周边组件迁移结果。
///
/// 原 `FFBottomDockV2View.swift` 尾部的 `FFDockGlassUnitID`、`dockCanvas()`、`orbSurface()`
/// 等件随旧文件删除，但它们是**通用件**：新视图、特殊卡底坞、单测都在用。
/// 这里保留唯一实现，并顺手把两处 HIG 违规降级（旧版在展开卡内部还挂了第二层玻璃）。

// MARK: - 玻璃单元稳定 ID

/// 整条底坞只有一个命名空间，ID 也必须只有这一份清单 —— 写两遍就会在换态时配对失败，
/// morph 退化成「淡出淡入」。
enum FFDockGlassUnitID {
    static let pill = "pill"
    static let filter = "filter"
    static let aiBar = "aibar"
    static let aiOrb = "orb-ai"
    static let overflow = "orb-overflow"
    static let ruleMore = "rule-more"
    /// 预览双层：上层胶片轨道 / 下层媒体控制栏。
    static let filmstrip = "filmstrip"
    static let mediaBar = "mediabar"
    static func action(_ action: FFBottomDockAction) -> String { "orb-\(action.rawValue)" }
    static func rule(_ action: FFQuickOrganizeAction) -> String { "rule-\(action.rawValue)" }
}

// MARK: - 画布与玻璃表面

extension View {
    /// 把四边透明画布画在 `GlassEffectContainer` **内部**。
    ///
    /// 为什么必须在容器内部：macOS 26 的容器是独立 Metal 合成层，严格按自身 bounds
    /// 裁切内部所有玻璃折射与融合桥。画布挂在容器外面时，容器自己仍只有内容那么大，
    /// 外层扩再多 buffer 也没用。
    ///
    /// 内衬四边各 16pt，与 `FFWindowDockOverlayHost` 的 frame 外扩 **1:1 严格抵消**；
    /// 这条不变量是「胶囊底边落在哪」的唯一真源。
    func dockCanvas() -> some View {
        self
            .padding(.leading, FFDockCanvasBuffer.render)
            .padding(.trailing, FFDockCanvasBuffer.render)
            .padding(.top, FFDockCanvasBuffer.render)
            .padding(.bottom, FFDockCanvasBuffer.bottomShadow)
    }

    /// 圆钮表面：正常态直走原生 `.glassEffect` + `glassEffectID`，仅「降低透明度」时回退实底。
    ///
    /// 为什么正常态必须清空手绘层：玻璃叠加在实底**之上**合成，实底会把折射与边缘高光
    /// 整片盖死，圆钮在真机上读作「一块磨砂白片」。但玻璃在「降低透明度」下按系统语义
    /// 是**空**的，此时圆钮会整个消失，所以保留实底分支。
    @ViewBuilder
    func orbSurface(isDark: Bool, reduceTransparency: Bool,
                    glassID: String, namespace: Namespace.ID) -> some View {
        if reduceTransparency {
            self.background(Circle().fill(Color(nsColor: FFUnifiedDockSurface.orbBaseColor(isDark: isDark))))
                .overlay(Circle().strokeBorder(
                    Color(nsColor: FFUnifiedDockSurface.orbRingColor(isDark: isDark)), lineWidth: 0.5))
        } else {
            self.glassEffect(.regular.interactive(), in: Circle())
                // 浅色态圆钮补 0.5pt 轻轮廓：38/40pt 玻璃圆钮落在纯白列表上时，
                // 边缘只靠玻璃自身折射定界，1× 屏几乎读不出「这里有一枚钮」。
                // 这是**描边**不是实底，玻璃折射不受影响；深色态不加（深底上自带亮边）。
                .overlay {
                    if !isDark {
                        Circle().strokeBorder(Color.black.opacity(0.09), lineWidth: 0.5)
                    }
                }
                .glassEffectID(glassID, in: namespace)
        }
    }
}

// MARK: - AI 圆钮表面（原生玻璃 + 轻紫 tint；降透明时回退实底）

/// AI 圆钮在「降低透明度」下的实底回退。
///
/// 玻璃在 `accessibilityReduceTransparency == true` 时按系统语义是**空**的，
/// 此时圆钮会整个消失。这是系统明确要求「提高对比度」的场景，回退实底既符合无障碍规范，
/// 也不污染正常态。
struct FFAIOrbFallbackSurface: ViewModifier {
    let isDark: Bool
    let enabled: Bool
    let size: CGFloat
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            let purple = Color(nsColor: FFDesign.Color.aiAccent)
            let blue = Color(nsColor: FFDesign.Color.srgb(10.0 / 255.0, 132.0 / 255.0, 1.0, alpha: 1))
            let base = Color(nsColor: FFUnifiedDockSurface.baseColor(isDark: isDark))
            content
                .background(
                    Circle().fill(RadialGradient(
                        stops: enabled
                            ? [.init(color: purple.opacity(isDark ? 0.36 : 0.22), location: 0),
                               .init(color: blue.opacity(isDark ? 0.18 : 0.12), location: 0.55),
                               .init(color: base, location: 1)]
                            : [.init(color: base, location: 0),
                               .init(color: base, location: 1)],
                        center: UnitPoint(x: 0.28, y: 0.22),
                        startRadius: 0,
                        endRadius: size * 1.1))
                )
                .overlay(Circle().strokeBorder(purple.opacity(enabled ? 0.38 : 0), lineWidth: 0.5))
        } else {
            content
        }
    }
}

/// AI 圆钮的原生玻璃层。
///
/// 正常态只挂 `.glassEffect`（开态带紫 tint）。紫光不是装饰：AI 圆钮与普通圆钮同尺寸，
/// 只有这层带蓝紫的散射光才能在纯白卡上把「AI 入口」与「普通动作钮」区分开。
/// tint 严格 <= 0.14（`aiOrbTintAlpha`），否则圆钮读作一团紫块。
struct FFAIOrbGlassSurface: ViewModifier {
    let isDark: Bool
    let enabled: Bool
    let reduceTransparency: Bool
    let glassID: String
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        let purple = Color(nsColor: FFDesign.Color.aiAccent)
        if reduceTransparency {
            content.overlay(Circle().strokeBorder(purple.opacity(enabled ? 0.44 : 0.10), lineWidth: 0.8))
        } else if enabled {
            content.glassEffect(
                .regular.tint(purple.opacity(FFUnifiedDockSurface.aiOrbTintAlpha)).interactive(),
                in: Circle())
                .glassEffectID(glassID, in: namespace)
        } else {
            content.glassEffect(.regular.interactive(), in: Circle())
                .glassEffectID(glassID, in: namespace)
        }
    }
}