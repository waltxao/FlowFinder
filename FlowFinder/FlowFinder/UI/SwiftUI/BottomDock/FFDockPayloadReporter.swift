import SwiftUI

/// Wave 1 · 工具卡 → 窗口级底坞的**单向**上报 modifier。
///
/// 为什么用 modifier 而不是在每张卡里写 `.onAppear` + `.onChange`：
/// 卡片内部的勾选/差异/帧索引分散在各自 `@State` 里，逐个 `onChange` 会退化成
/// 一堆容易漏写的交叉赋值（漏一处就是「底坞停在上一帧的数据上」这种幽灵缺陷）。
/// 这里只认一个入口：每次 body 求值把整份载荷推给盒子，盒子自己做等值早退。
///
/// 卡片**只写不读**，因此不存在「底坞反过来改卡片状态」的环路。
struct FFDockPayloadReporter: ViewModifier {
    let box: FFDockPayloadBox?
    let payload: FFDockPayload

    func body(content: Content) -> some View {
        content.onAppear { box?.update(payload) }
            .onChange(of: payload) { _, next in box?.update(next) }
    }
}