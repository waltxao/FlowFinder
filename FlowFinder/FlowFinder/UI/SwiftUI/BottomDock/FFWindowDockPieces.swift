import SwiftUI
import AppKit

/// Wave 1 · 窗口级底坞的通用件与浮层（药丸 / 圆钮 / 槽位 / 气泡 / 规则条 / AI 条）。
///
/// 拆分依据是**本来就存在的边界**：常驻五态结构在 `FFWindowDockView`，
/// 只在点击/快捷键后出现的浮层与输入类件在这里。两者共用同一份 `@State` 与颜色派生
/// （同一 extension 家族、同一 `FFWindowDockView` 类型），零重复定义。

extension FFWindowDockView {

    // MARK: - 主药丸

    /// 主药丸容器：统一玻璃 + 左内边距 12pt。
    ///
    /// 为什么这里**不挂**任何自绘投影：`.glassEffect` 生成独立合成层，自绘 `shadowPath`
    /// 与 `.shadow()` 要么落在玻璃之下被盖死，要么被 `GlassEffectContainer` 按形状并集裁平。
    /// 浮起完全交给系统材质，命中区仍撑满整块胶囊。
    @ViewBuilder
    func mainPill<Content: View>(tap: (() -> Void)?,
                                 @ViewBuilder content: () -> Content) -> some View {
        let body = content()
            .padding(.leading, FFUnifiedDockMetrics.pillLeadingInset)
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity,
                   minHeight: FFUnifiedDockMetrics.pillHeight,
                   maxHeight: FFUnifiedDockMetrics.pillHeight,
                   alignment: .leading)
            .contentShape(Capsule(style: .continuous))
        // 命中区必须在**玻璃之外**：把 Button 包在 `.glassEffect` 内部时，按钮的
        // contentShape 只覆盖内容矩形而非胶囊轮廓，点胶囊左右圆角就会落空。
        Group {
            if let tap {
                Button(action: tap) {
                    body
                        .frame(minWidth: FFUnifiedDockMetrics.minPillWidth,
                               maxWidth: .infinity,
                               minHeight: FFUnifiedDockMetrics.pillHeight,
                               maxHeight: FFUnifiedDockMetrics.pillHeight)
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help("点击展开文件详细信息")
                .accessibilityIdentifier("unifiedDock.mainPill")
            } else {
                body
                    .frame(minWidth: FFUnifiedDockMetrics.minPillWidth,
                           maxWidth: .infinity,
                           minHeight: FFUnifiedDockMetrics.pillHeight,
                           maxHeight: FFUnifiedDockMetrics.pillHeight)
                    .accessibilityIdentifier("unifiedDock.mainPill")
            }
        }
        .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        // 浅色态轻描边：白底列表 + 白玻璃胶囊时上沿几乎隐形，0.5pt / 0.09 的黑环
        // 只是在玻璃**之上**描一圈轮廓，不垫任何实底 —— 保住折射又让边界一眼可辨。
        // 深色态不加：深底上玻璃自带亮边，再描一圈会读作「发灰的硬边」。
        .overlay {
            if !isDark {
                Capsule(style: .continuous)
                    .strokeBorder(Color.black.opacity(0.09), lineWidth: 0.5)
            }
        }
        .glassEffectID(FFDockGlassUnitID.pill, in: dockNamespace)
    }

    @ViewBuilder
    var directoryGlyph: some View {
        if let image = model.iconImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: FFIconResolver.symbol(for: model.iconName))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(secondaryColor)
                .frame(width: 26, height: 26)
        }
    }

    /// 选中项 → 符号（目录用 folder、图片用 photo、其它文档用 doc）。
    ///
    /// 抽成 static 纯函数：单测可直接断言「选 .png 不该出文件夹图标」，
    /// 不必去渲染整条底坞。
    static func selectionSymbol(for entry: FileEntry?) -> String {
        guard let entry else { return "doc" }
        if entry.isDirectory { return "folder" }
        let ext = (entry.path as NSString).pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp",
                                      "tiff", "bmp", "svg", "raw", "psd"]
        if imageExts.contains(ext) { return "photo" }
        return "doc"
    }

    var thumbnailStack: some View {
        ZStack(alignment: .bottomTrailing) {
            if model.selectedThumbnails.isEmpty {
                // Wave 4C · W4C-9 #13：**按选中项真实类型派生符号**。
                //
                // 旧实现无脑读 `model.iconName`，而它的默认值是 `.folder` ——
                // 于是选中一张 `.png`、缩略图还没回填时，主药丸左侧画的是蓝底文件夹图标，
                // 读起来像「你选中的是一个文件夹」。现在按 isDirectory / 扩展名分派。
                Image(systemName: model.selectedCount > 1
                      ? "square.on.square"
                      : Self.selectionSymbol(for: model.payload.selectedFiles.first))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
                    .background(accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            ForEach(Array(model.selectedThumbnails.prefix(3).enumerated().reversed()), id: \.offset) { index, image in
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .offset(x: CGFloat(index) * 4, y: CGFloat(index) * -2)
            }
            if model.selectedCount > 1 {
                Text("\(model.selectedCount)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: model.accent)))
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Capsule().fill(accentColor))
                    .offset(x: 5, y: 4)
            }
        }
        .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
    }

    // MARK: - 槽位圆钮群

    /// 槽位圆钮群（按 `FFBottomDockSlotMath` 的结果）。
    /// 顺序即外露优先级，`…` 紧贴 `✦` 左侧，`✦` 恒定最右。
    @ViewBuilder
    func slotOrbs(orbSize: CGFloat) -> some View {
        ForEach(Array(model.slots.enumerated()), id: \.offset) { _, slot in
            switch slot {
            case .action(let action):
                if action == .moveTo {
                    moveToOrb(size: orbSize)
                } else {
                    orbButton(symbol: FFDockActionCatalog.symbol(for: action),
                              help: FFDockActionCatalog.title(for: action),
                              tint: action == .trash ? dangerColor : labelColor,
                              size: orbSize,
                              identifier: "unifiedDock.orb.\(action.rawValue)",
                              glassID: FFDockGlassUnitID.action(action)) {
                        callbacks.action(action)
                    }
                }
            case .overflow:
                overflowOrb(size: orbSize)
            case .ai:
                aiOrb(size: FFUnifiedDockMetrics.aiOrbSize)
            }
        }
    }

    func overflowOrb(size: CGFloat) -> some View {
        Button { overflowOpen.toggle() } label: {
            orbGlyph(symbol: "ellipsis", tint: labelColor, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency,
                    glassID: FFDockGlassUnitID.overflow, namespace: dockNamespace)
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help("更多操作")
        .accessibilityIdentifier("unifiedDock.orb.overflow")
        .ffGlassPopover(isPresented: $overflowOpen, anchorSide: .above, overDock: true) {
            VStack(alignment: .leading, spacing: 2) {
                Text("更多操作与工具")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.top, 4)
                ForEach(Array(model.overflowActions.enumerated()), id: \.offset) { _, action in
                    Button {
                        overflowOpen = false
                        callbacks.action(action)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: FFDockActionCatalog.symbol(for: action))
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 14)
                            Text(FFDockActionCatalog.title(for: action))
                                .font(.system(size: 12))
                            Spacer(minLength: 12)
                        }
                        .foregroundStyle(action == .trash ? dangerColor : labelColor)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .frame(minWidth: 190, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
    }

    func moveToOrb(size: CGFloat) -> some View {
        Button { moveToOpen.toggle() } label: {
            orbGlyph(symbol: FFDockActionCatalog.symbol(for: .moveTo), tint: labelColor, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency,
                    glassID: FFDockGlassUnitID.action(.moveTo), namespace: dockNamespace)
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help("移动到另一张卡片或文件夹…")
        .accessibilityLabel("移动到另一张卡片或文件夹")
        .accessibilityIdentifier("unifiedDock.orb.moveTo")
        .ffGlassPopover(isPresented: $moveToOpen, anchorSide: .above, overDock: true) { moveToPopover }
    }

    func orbButton(symbol: String, help: String, tint: Color, size: CGFloat,
                   identifier: String, glassID: String,
                   action tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            orbGlyph(symbol: symbol, tint: tint, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency,
                    glassID: glassID, namespace: dockNamespace)
        // 圆钮是固定 38/40pt 的实体，绝不能参与主药丸的宽度压缩。
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help(help)
        .accessibilityIdentifier(identifier)
    }

    func orbGlyph(symbol: String, tint: Color, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.31, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }

    func aiOrb(size: CGFloat) -> some View {
        Button { callbacks.openAI() } label: {
            Image(systemName: model.localAIEnabled ? "sparkles" : "magnifyingglass")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(model.localAIEnabled ? aiPurple : secondaryColor)
                .frame(width: size, height: size)
                .modifier(FFAIOrbFallbackSurface(isDark: isDark,
                                                 enabled: model.localAIEnabled,
                                                 size: size,
                                                 reduceTransparency: reduceTransparency))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(FFAIOrbGlassSurface(isDark: isDark,
                                      enabled: model.localAIEnabled,
                                      reduceTransparency: reduceTransparency,
                                      glassID: FFDockGlassUnitID.aiOrb,
                                      namespace: dockNamespace))
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help(model.localAIEnabled
              ? "AI 整理与语义搜索 (⌘K) · 右键切换本地 AI"
              : "本地搜索 (⌘K)")
        .contextMenu {
            Button(model.localAIEnabled ? "关闭本地 AI（仅本地规则）" : "开启本地 AI") {
                callbacks.killSwitch()
            }
        }
        .accessibilityIdentifier("unifiedDock.aiOrb")
    }
}