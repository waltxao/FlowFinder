import SwiftUI
import AppKit

/// Wave 1 · 第三阶段：四张特殊卡在**窗口级底坞**里的专属形态。
///
/// SSOT 第 2 节逐卡定义（查重 / 同步 / 标签 / 预览），共同点：
///   · 卡片内部**不再**有任何私有底栏（`FFCardGlassBottomDock` 已全仓删除）；
///   · 浮现条件由 `FFDockPayload.shouldReveal(for:)` 统一判（0 勾选 / 无差异 → 隐退）；
///   · 全部走同一份 `.glassEffect` 悬浮控制层，展开类内容走纯实度语义表面。

extension FFWindowDockView {

    // W4B-0.12：**不再**在这里定义 `thumbnails` 计算属性。
    
    // 计算属性 `{ .shared }` 读它不会建立任何订阅 —— 异步解码完成后 SwiftUI 不重绘，
    // 胶片帧永久卡在 "photo" 占位。现由 `FFWindowDockView` 以 `@ObservedObject` 持有，
    // 本 extension 直接读那个属性（同一实例，仍是按路径只生成一次）。

    // MARK: - BLAKE3 查重（勾选 >= 1 才浮现）

    var dedupDock: some View {
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            mainPill(tap: nil) {
                HStack(spacing: 10) {
                    Image(systemName: "square.on.square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(dangerColor)
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("待清理 \(model.payload.markedCount) 项")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(labelColor)
                            .lineLimit(1)
                        Text(model.payload.reclaimableText.isEmpty
                             ? "标记的副本将被移入废纸篓（可撤销）"
                             : "可释放 \(model.payload.reclaimableText)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(secondaryColor)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            Button { callbacks.trashMarked() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("移入废纸篓")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(model.payload.canTrashMarked ? Color.white : secondaryColor)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule(style: .continuous)
                        .fill(model.payload.canTrashMarked
                              ? Color(nsColor: FFDesign.Color.srgb(0.78, 0.18, 0.16))
                              : Color.primary.opacity(0.08))
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!model.payload.canTrashMarked)
            .help("把标记的副本移入废纸篓（可 ⌘Z 撤销）")
            .accessibilityIdentifier("unifiedDock.dedup.trash")
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 双向目录同步（检出差异才浮现）

    var syncDock: some View {
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            mainPill(tap: nil) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("+\(model.payload.addedCount) 新增 · ~\(model.payload.overwrittenCount) 覆盖 · !\(model.payload.conflictCount) 冲突")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(labelColor)
                            .lineLimit(1)
                            .monospacedDigit()
                        Text("共 \(model.payload.diffTotal) 项差异 · 比对只读，执行前可预演")
                            .font(.system(size: 10.5))
                            .foregroundStyle(secondaryColor)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            orbButton(symbol: "eye",
                      help: "预演同步结果（不写盘）",
                      tint: labelColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.sync.preview",
                      glassID: FFDockGlassUnitID.action(.showInfo)) { callbacks.syncCompare() }
            Button { callbacks.syncExecute() } label: {
                let canExecute = model.payload.diffTotal > 0
                Text("执行同步")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 13)
                    .frame(height: 30)
                    // B19：禁用态**不**给整体降透明度（白字会被一起压到 45%，
                    // 压在淡色底上对比度约 1.2:1 读不出来），而是换「浅灰底 + 次要文字」。
                    .foregroundStyle(canExecute ? Color.white : secondaryColor)
                    .background(Capsule(style: .continuous)
                        .fill(canExecute ? accentColor : Color.primary.opacity(0.08)))
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(model.payload.diffTotal == 0)
            .help("按当前方向执行同步")
            .accessibilityIdentifier("unifiedDock.sync.execute")
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 标签与规则（勾选后浮现）

    var tagDock: some View {
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            mainPill(tap: nil) {
                HStack(spacing: 10) {
                    Image(systemName: "tag")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 26, height: 26)
                    Text("已选 \(model.payload.tagSelectionCount) 项规则 / 标签")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            orbButton(symbol: "play.fill",
                      help: "立即运行选中的规则",
                      tint: labelColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.tag.run",
                      glassID: FFDockGlassUnitID.action(.copy)) { callbacks.tagRun() }
            orbButton(symbol: "trash",
                      help: "删除选中的规则 / 标签",
                      tint: dangerColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.tag.delete",
                      glassID: FFDockGlassUnitID.action(.trash)) { callbacks.tagDelete() }
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 预览 / 编辑（双层 58 + 10 + 44，或源码态单层）

    /// 多图媒体态：上层 58pt 胶片轨道、10pt 间距、下层 44pt 媒体控制栏。
    /// 单图层 / 源码态 / 失焦时胶片层整组隐退（控制器把 capability 换成 `.preview(.source)`
    /// 或 `.none`），卡片回到 100% 全出血。
    @ViewBuilder
    func previewDock(mode: FFDockPreviewMode) -> some View {
        switch mode {
        case .source:
            // 单层态：四边画布由这里唯一给出。
            mediaBarRow
                .dockCanvas()
                .frame(maxWidth: .infinity, alignment: .center)
        case .media:
            // 双层态：画布**只**套在 VStack 上，内层 `mediaBarRow` 是裸内容。
            // 曾经 mediaBar 自己带 `.dockCanvas()`，双层态于是叠了两层 16pt 内衬，
            // 实测上层胶片轨被推高、下层控制条错位 32pt。
            VStack(spacing: FFUnifiedDockMetrics.ruleStripGap) {
                filmstrip
                mediaBarRow
            }
            .dockCanvas()
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    /// 上层 58pt 胶片轨道：当前帧高亮微抬，左右各露 3 帧。
    ///
    /// 为什么不用 `ScrollView(.horizontal)`：全仓硬门槛（static-scan 第 11 项）0 容忍 ——
    /// 底坞这条轨道只有 58pt 高，横向滚动条与滚动手势在这里既挤又抢事件，
    /// 而「看上一张 / 下一张」本来就是 `‹ ›` 的职责。现在按当前帧取一个固定窗口，
    /// 帧数超出时两端显示「还有 N 张」的淡出提示，点击仍可跳帧。
    var filmstrip: some View {
        let playlist = model.payload.previewPlaylist
        let index = model.payload.previewIndex
        let window = Self.filmstripWindow(count: playlist.count, current: index)
        return HStack(spacing: 6) {
            if playlist.isEmpty {
                Text("没有可预览的图片")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryColor)
                    .padding(.horizontal, 12)
            } else {
                if window.lowerBound > 0 {
                    Text("\(window.lowerBound)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .monospacedDigit()
                        .padding(.leading, 8)
                }
                ForEach(Array(window), id: \.self) { offset in
                    filmstripThumb(offset: offset,
                                   entry: playlist[offset],
                                   isCurrent: offset == index)
                }
                if window.upperBound < playlist.count {
                    Text("\(playlist.count - window.upperBound)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .monospacedDigit()
                        .padding(.trailing, 8)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 58)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.09),
                              lineWidth: 0.5)
        )
        .glassEffectID(FFDockGlassUnitID.filmstrip, in: dockNamespace)
        .accessibilityIdentifier("unifiedDock.preview.filmstrip")
    }

    /// 胶片窗口：以当前帧为中心取最多 7 帧（`FFUnifiedDockMetrics.filmstripWindow`），
    /// 首尾自动贴边，不产生「中间空一格」的抖动。
    static func filmstripWindow(count: Int, current: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let span = min(count, FFUnifiedDockMetrics.filmstripWindow)
        let clamped = max(0, min(current, count - 1))
        var start = clamped - span / 2
        start = max(0, min(start, count - span))
        return start..<(start + span)
    }

    /// 单帧：缩略图 + 当前帧强调下划线。
    ///
    /// 缩略图走 `FFDedupThumbnailLoader`（异步、按路径缓存），**不在 body 里同步取图标** ——
    /// 底坞每次选中变化都会重算，同步 `NSWorkspace.icon` 会让 `→` 连按出现可感知的卡顿。
    func filmstripThumb(offset: Int, entry: FileEntry, isCurrent: Bool) -> some View {
        let thumb = thumbnails.image(for: entry.path, size: 34)
        return Button {
            callbacks.previewStep(offset - model.payload.previewIndex)
        } label: {
            VStack(spacing: 2) {
                Group {
                    if let thumb {
                        Image(nsImage: thumb)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(secondaryColor)
                    }
                }
                .frame(width: 34, height: 34)
                Rectangle()
                    .fill(isCurrent ? accentColor : Color.clear)
                    .frame(height: 2)
                    .clipShape(Capsule(style: .continuous))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isCurrent ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(entry.name)
    }

    /// 下层 44pt 媒体控制栏：‹ 帧序号 › / 胶片显隐 / 旋转 / 外部打开 / ✦。
    ///
    /// **裸内容**：不带 `.dockCanvas()`。四边画布由 `previewDock(mode:)` 在唯一位置给出 ——
    /// 双层态套在 `VStack` 上、单层态套在本行上。内层再套一层会让双层态叠出 32pt 内衬。
    var mediaBarRow: some View {
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            mainPill(tap: nil) {
                HStack(spacing: 10) {
                    Button { callbacks.previewStep(-1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(labelColor)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("上一张 (←)")
                    .accessibilityIdentifier("unifiedDock.preview.prev")
                    Text(previewCounter)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(labelColor)
                        .monospacedDigit()
                        .frame(minWidth: 56)
                    Button { callbacks.previewStep(1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(labelColor)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("下一张 (→)")
                    .accessibilityIdentifier("unifiedDock.preview.next")
                    Text(currentPreviewName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
            }
            orbButton(symbol: "rectangle.on.rectangle",
                      help: "显示 / 隐藏胶片轨道",
                      tint: labelColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.preview.filmstripToggle",
                      glassID: FFDockGlassUnitID.action(.showInfo)) { callbacks.previewToggleFilmstrip() }
            orbButton(symbol: "rotate.right",
                      help: "顺时针旋转",
                      tint: labelColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.preview.rotate",
                      glassID: FFDockGlassUnitID.action(.rename)) { callbacks.previewRotate() }
            orbButton(symbol: "arrow.up.forward.app",
                      help: "用默认应用打开",
                      tint: labelColor,
                      size: FFUnifiedDockMetrics.orbSize,
                      identifier: "unifiedDock.preview.openExternal",
                      glassID: FFDockGlassUnitID.action(.share)) { callbacks.previewOpenExternal() }
            aiOrb(size: FFUnifiedDockMetrics.aiOrbSize)
        }
    }

    var previewCounter: String {
        let total = model.payload.previewPlaylist.count
        guard total > 0 else { return "—" }
        return "\(min(model.payload.previewIndex + 1, total)) / \(total)"
    }

    var currentPreviewName: String {
        let list = model.payload.previewPlaylist
        guard list.indices.contains(model.payload.previewIndex) else { return "" }
        return list[model.payload.previewIndex].name
    }
}