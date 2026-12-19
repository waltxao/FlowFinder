import SwiftUI
import AppKit

/// Wave 1 · 窗口级底坞的浮层与输入类子视图（气泡 / 规则条 / AI 条）。

extension FFWindowDockView {

    // MARK: - 移动到… 气泡

    var moveToPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("确认移动 \(model.selectedCount) 项")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.top, 4)
            if model.moveTargets.isEmpty {
                Text("没有可移动的目标卡片")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 4)
            } else {
                ForEach([FFDockMoveTargetGroup.visible, .stacked], id: \.rawValue) { group in
                    let items = model.moveTargets.filter { $0.group == group }
                    if !items.isEmpty {
                        if group == .stacked || model.moveTargets.contains(where: { $0.group == .visible }) {
                            Text(group.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.top, 4)
                        }
                        ForEach(items) { target in
                            Button {
                                moveToOpen = false
                                callbacks.moveTo(target.id)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(target.name)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 12)
                                    Text(target.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .frame(minWidth: 200, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(target.id)
                        }
                    }
                }
            }
            Divider().padding(.vertical, 3)
            Button {
                moveToOpen = false
                callbacks.chooseFolder()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                    Text("选择其他文件夹…")
                        .font(.system(size: 12))
                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .frame(minWidth: 200, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在磁盘上挑一个目标文件夹")
            .accessibilityIdentifier("unifiedDock.orb.moveTo.chooseFolder")
        }
        .padding(6)
    }

    // MARK: - 规则药丸条（双层玻璃的上层，间距 10pt）

    var ruleStrip: some View {
        let plan = FFRuleStripPlanner.plan(
            titles: model.aiRules.map(\.title),
            availableWidth: max(160, model.cardWidth - FFUnifiedDockMetrics.canvasHorizontalInset * 2)
        )
        return HStack(spacing: 6) {
            ForEach(Array(model.aiRules.prefix(plan.visibleCount))) { rule in
                rulePill(rule)
            }
            if plan.overflowCount > 0 {
                moreRulesPill(Array(model.aiRules.suffix(plan.overflowCount)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
    }

    func rulePill(_ rule: FFDockAIRule) -> some View {
        Button {
            callbacks.aiRule(rule.action)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: rule.isAI ? "sparkles" : "bolt.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(rule.isAI ? aiPurple : secondaryColor)
                Text(rule.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 11)
            .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        .glassEffectID(FFDockGlassUnitID.rule(rule.action), in: dockNamespace)
        .help(rule.isAI ? "\(rule.title)（AI）" : "\(rule.title)（本地）")
        .accessibilityIdentifier("unifiedDock.rule.\(rule.action.rawValue)")
    }

    func moreRulesPill(_ hidden: [FFDockAIRule]) -> some View {
        Button { overflowRulesOpen.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                Text("更多规则")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 11)
            .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        .glassEffectID(FFDockGlassUnitID.ruleMore, in: dockNamespace)
        .help("还有 \(hidden.count) 条整理规则")
        .accessibilityIdentifier("unifiedDock.rule.more")
        .ffGlassPopover(isPresented: $overflowRulesOpen, anchorSide: .above, overDock: true) {
            VStack(alignment: .leading, spacing: 2) {
                Text("更多整理规则")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.top, 4)
                ForEach(hidden) { rule in
                    Button {
                        overflowRulesOpen = false
                        callbacks.aiRule(rule.action)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: rule.isAI ? "sparkles" : "bolt.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 14)
                                .foregroundStyle(rule.isAI ? aiPurple : secondaryColor)
                            Text(rule.title)
                                .font(.system(size: 12))
                                .foregroundStyle(labelColor)
                            Spacer(minLength: 12)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .frame(minWidth: 170, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("unifiedDock.ruleMore.\(rule.action.rawValue)")
                }
            }
            .padding(6)
        }
    }

    // MARK: - AI 输入条（双层玻璃的下层）

    var aiBar: some View {
        HStack(spacing: 9) {
            Image(systemName: model.localAIEnabled ? "sparkles" : "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.localAIEnabled ? aiPurple : secondaryColor)
            TextField(model.aiPlaceholder, text: $aiDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(labelColor)
                .focused($aiFocused)
                .onSubmit { submitAI() }
                .onExitCommand { callbacks.closeAI() }
                .onChange(of: aiDraft) { _, newValue in callbacks.aiQueryChange(newValue) }
                .accessibilityIdentifier("unifiedDock.aiField")
            Button { callbacks.closeAI() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("退出输入条 (Esc)")
            .accessibilityIdentifier("unifiedDock.aiClose")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: FFUnifiedDockMetrics.aiBarHeight)
        .glassEffect(.regular.tint(aiPurple.opacity(FFUnifiedDockSurface.aiOrbTintAlpha)).interactive(),
                     in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(aiPurple.opacity(model.localAIEnabled ? 0.44 : 0.10), lineWidth: 0.8)
        )
        .glassEffectID(FFDockGlassUnitID.aiBar, in: dockNamespace)
        .onAppear { aiFocused = true }
    }
}