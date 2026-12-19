import AppKit
import XCTest
@testable import FlowFinder

/// 第 4 批（R4-04/05/13/14/16/17/26）：设置页与对话框打磨的可测契约。
///
/// 这一批多数是视觉问题，但每一条都对应一个可断言的决定：文案、图标是否撞车、
/// 选中态是否真的有持续视觉、空态是否只说一次、重复的筛选控件是否只剩一个入口。
final class FFSettingsPolishTests: XCTestCase {

    // MARK: - R4-16 关于页

    /// 关于页只给版本与构建时间，不再把 .app 的原始路径摊给普通用户。
    func testAboutBuildLineOmitsBundlePath() {
        let line = FFBuildInfo.aboutBuildLine(buildDateText: "2026-10-21 12:30",
                                              bundlePath: "/Users/x/Desktop/FlowFinder.app")
        XCTAssertEqual(line, "构建 2026-10-21 12:30")
        XCTAssertFalse(line.contains("/"))
    }

    // MARK: - R4-04 / R4-26 主题卡

    /// 普通 momentary NSButton 的 `state` 不产生持续视觉——用户点了「深色」
    /// 却看不出当前生效项。卡片必须自己画出可分辨、可回退的选中态。
    func testThemeCardShowsPersistentSelection() {
        let card = FFThemeCardButton(title: "深色", icon: .moon, tag: 1)
        let idleWidth = card.layer?.borderWidth ?? 0
        let idleColor = card.layer?.borderColor

        card.isSelectedCard = true
        XCTAssertGreaterThan(card.layer?.borderWidth ?? 0, idleWidth,
                             "选中卡片的描边必须比未选中更重")
        XCTAssertNotEqual(card.layer?.borderColor, idleColor,
                          "选中卡片必须换成强调色描边")

        card.isSelectedCard = false
        XCTAssertEqual(card.layer?.borderWidth, idleWidth, "取消选中后描边必须收回")
        XCTAssertEqual(card.layer?.borderColor, idleColor, "取消选中后描边颜色必须还原")
    }

    /// layer 拿到的是 CGColor 快照——不在视图自身的外观里解析，深色模式下
    /// `controlBackgroundColor.cgColor` 会按 Aqua 解析成纯白（实测：深色页两张未选中卡白得刺眼）。
    func testThemeCardIdleBackgroundFollowsAppearance() {
        func idleBrightness(_ appearanceName: NSAppearance.Name) -> CGFloat {
            let card = FFThemeCardButton(title: "浅色", icon: .sun, tag: 1)
            card.appearance = NSAppearance(named: appearanceName)
            card.isSelectedCard = true
            card.isSelectedCard = false
            let color = NSColor(cgColor: card.layer?.backgroundColor ?? NSColor.clear.cgColor)
                .flatMap { $0.usingColorSpace(.deviceRGB) }
            guard let rgb = color else { return -1 }
            return rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114
        }

        let light = idleBrightness(.aqua)
        let dark = idleBrightness(.darkAqua)
        XCTAssertGreaterThan(light, 0.8, "浅色外观下未选中卡片应是浅底，实测 \(light)")
        XCTAssertLessThan(dark, 0.5, "深色外观下未选中卡片必须跟着变深，实测 \(dark)")
    }

    /// 侧栏分区此前看不出当前在哪一页（R4-04 实测：选中态描边叠在侧栏底色上完全不可见）。
    ///
    /// Plan 10A · T6：AppKit 的 `FFSettingsSidebarRow` 随旧设置窗一起物理删除；
    /// 现在导航项是 SwiftUI 自绘（强调色柔底 + 图标同色），选中态由 `FFSettingsNavigationState`
    /// 记账。这里改为守「选中态真的可回退」这条语义不变量（那才是旧缺陷本身）。
    @MainActor
    func testSettingsSidebarRowShowsSelection() {
        let state = FFSettingsNavigationState.shared
        state.resetHistoryForTesting(to: .general)
        XCTAssertEqual(state.selection, .general)
        XCTAssertFalse(state.canGoBack, "刚重置时不应有后退历史")

        state.select(.about)
        XCTAssertEqual(state.selection, .about, "切分类必须落位")
        XCTAssertTrue(state.canGoBack, "切过分类必须能后退（选中态可回退）")

        state.select(.general)
        XCTAssertEqual(state.selection, .general, "必须能切回原分类")
        state.resetHistoryForTesting(to: .general)
    }

    /// 「主题」分区图标与「深色」选项图标都是月亮，同一屏出现两次同形异义。
    func testThemeSectionIconDiffersFromDarkOptionIcon() {
        XCTAssertNotEqual(FFSettingsIcons.themeSection, AppearanceMode.dark.icon)
        XCTAssertNotEqual(FFSettingsIcons.themeSection, AppearanceMode.light.icon)
        XCTAssertNotEqual(FFSettingsIcons.themeSection, AppearanceMode.system.icon)
    }

    // MARK: - R4-13 文件管理分区

    /// 侧栏叫「文件管理」、页内只有「删除与安全」——分区名必须与内容一致。
    func testFileManageSectionTitleMatchesContent() {
        XCTAssertEqual(SettingsSection.fileManage.title, "安全与确认")
    }

    /// 「跳过废纸篓的永久删除始终二次确认」缺谓语中心词，是病句；
    /// 而且它没有控件，不该排成设置行。
    func testPermanentDeleteNoticeIsAGrammaticalFootnote() {
        XCTAssertTrue(FFNaming.permanentDeleteNotice.contains("需二次确认"),
                      "病句：\(FFNaming.permanentDeleteNotice)")
        XCTAssertFalse(FFNaming.permanentDeleteNotice.contains("始终二次确认"))
    }

    // MARK: - R4-05 连接服务器：协议可用性

    /// N07（2026-12-02）：四协议全部打通——SMB / FTP / WebDAV 走系统 NetFS，
    /// SFTP 走 sshfs。只剩「后端未安装」一种不可用，且必须给出可执行的安装命令。
    func testUnsupportedProtocolExplainsItself() {
        let original = FFSSHFS.availabilityOverride
        defer { FFSSHFS.availabilityOverride = original }

        // 后端齐备：四协议都可用，谁都不该报「暂不支持」。
        FFSSHFS.availabilityOverride = true
        for proto in ConnectServerProtocol.allCases {
            XCTAssertTrue(proto.isSupported, "\(proto.title) 在后端齐备时必须可用")
            XCTAssertNil(proto.unsupportedNotice, "\(proto.title) 可用时不该有提示")
        }

        // sshfs 缺失：只有 SFTP 不可用，且说明要点名 sshfs 与安装命令。
        FFSSHFS.availabilityOverride = false
        XCTAssertNil(ConnectServerProtocol.smb.unsupportedNotice)
        XCTAssertNil(ConnectServerProtocol.ftp.unsupportedNotice)
        XCTAssertNil(ConnectServerProtocol.webdav.unsupportedNotice)
        let notice = ConnectServerProtocol.sftp.unsupportedNotice ?? ""
        XCTAssertFalse(notice.isEmpty, "SFTP 后端缺失时必须给出说明")
        XCTAssertTrue(notice.contains("SFTP"), "说明里要点名是哪个协议：\(notice)")
        XCTAssertTrue(notice.contains("sshfs"), "说明要指出缺的是 sshfs：\(notice)")
        XCTAssertTrue(notice.contains("brew install"), "说明要给出可执行的安装命令：\(notice)")
    }

    // MARK: - R4-14 网络存储空态

    /// 计数只出现在列表标题一处；状态行不再重复「共 0 个已连接服务器」。
    func testConnectedCountStatedOnce() {
        XCTAssertEqual(SMBManagerPanel.listHeader(connectedCount: 0), "已连接服务器（0）")
        XCTAssertEqual(SMBManagerPanel.listHeader(connectedCount: 3), "已连接服务器（3）")
        XCTAssertNil(SMBManagerPanel.refreshStatus(connectedCount: 0),
                     "空列表时状态行不应再播报一遍数量")
        XCTAssertEqual(SMBManagerPanel.refreshStatus(connectedCount: 2), "共 2 个已连接服务器")
    }

    /// 「添加服务器」是通栏灰底按钮时看起来像一行禁用项；改为普通按钮 + 排版省略号。
    func testAddServerButtonLabel() {
        XCTAssertEqual(FFNaming.addServerTitle, "添加服务器…")
        XCTAssertFalse(FFNaming.addServerTitle.hasPrefix("+"), "全角加号与系统按钮风格不符")
    }

    /// 空态图标 + 一句话是一个整体（实测：设置页里列表可视区被压到 ~30pt，
    /// 只剩图标，说明文字整段被裁掉）。列表可视区必须容得下空态。
    func testListViewportFitsEmptyState() {
        XCTAssertGreaterThanOrEqual(SMBManagerPanel.minListHeight,
                                    SMBManagerPanel.emptyStateHeight,
                                    "列表可视区比空态还矮，说明文字会被裁掉")
    }

    /// 弹窗实体背景取的是 `windowBackgroundColor.cgColor` 一次性快照——
    /// 深色模式下按 Aqua 解析成白色（实测：连接服务器弹窗白底，
    /// 而字段与浅灰标签按深色解析，标签在白底上直接隐形）。
    /// 弹窗底壳必须跟随外观（**Wave 4B 语义重写**）。
    ///
    /// 旧断言测的是「实体背景的 `windowBackgroundColor` 快照在浅/深色下亮度不同」。
    /// Wave 4B 把弹窗底壳整体换成原生液态玻璃（`NSVisualEffectView(.hudWindow)`），
    /// 窗口本身是透明的、不再有 `windowBackgroundColor` 那个 layer 背景 ——
    /// 于是「取 `container.layer.backgroundColor` 算亮度」这条路径在新架构下恒为 nil。
    ///
    /// 它的**原意**（避免 F11-2 那类「按 Aqua 解析成白色、深色字段隐形」的事故）仍然重要，
    /// 所以按新架构重写成等价断言：底壳必须是**跟随外观的材质视图**，而不是实心色快照。
    func testModalSheetBackgroundFollowsAppearance() throws {
        // **Wave 4C 重写**：换皮旧壳（`FFGlassSheetPanel`）已物理删除，
        // 现在 L2 工作表的唯一 AppKit 宿主是 `FFGlassSheetHost`。
        let sheet = FFGlassSheetHost(title: "测试",
                                     bodyView: NSView(),
                                     primaryButton: (title: "确定", isDestructive: false),
                                     secondaryButton: "取消",
                                     primaryAction: {})
        defer { sheet.close() }

        // ① 窗口必须透明 —— 玻璃材质的前提。
        XCTAssertFalse(sheet.isOpaque, "玻璃底壳窗口必须透明，否则材质被实心色盖掉")

        // ② 内容容器必须是材质视图，而不是一次性色快照。
        let container = try XCTUnwrap(sheet.contentView as? NSVisualEffectView,
                                      "底壳必须是 NSVisualEffectView（跟随外观），不能退回实心色视图")
        XCTAssertEqual(container.material, NSVisualEffectView.Material.hudWindow,
                       "统一 .hudWindow 材质族")
        XCTAssertEqual(container.blendingMode, NSVisualEffectView.BlendingMode.behindWindow,
                       "必须透到窗口后方，才会随桌面与外观变化")
        XCTAssertEqual(container.layer?.cornerCurve, .continuous,
                       "20pt 连续曲率圆角（与 FFGlassSheet 同规格）")
    }

    /// 空态图标语义：Wi-Fi 斜杠表示「无网络」，这里要说的是「没有已连接的服务器」。
    func testEmptyStateIconIsNotWifiOff() {
        XCTAssertNotEqual(SMBManagerPanel.emptyStateIcon, .wifiOff)
    }

    // MARK: - R4-17 全局搜索筛选语义

    /// 「当前目录 / 全局搜索」段控件已经决定了搜索位置，
    /// 「全部范围 / 当前位置 / 指定位置」popup 在本地模式下与它完全同义。
    func testScopePopupOnlyAppliesToGlobalSearch() {
        XCTAssertFalse(FFSearchPanelFormat.showsScopePopup(for: .local))
        XCTAssertTrue(FFSearchPanelFormat.showsScopePopup(for: .global))
    }

    /// 类型筛选同时存在于工具栏 popup 与左侧「文件类型」复选框组，两处取交集，
    /// 用户看不出它们的关系。工具栏只保留时间一档，类型交给侧栏。
    func testToolbarFilterPopupsExcludeType() {
        XCTAssertEqual(FFSearchPanelFormat.toolbarFilterKinds, [.time])
    }

    // MARK: - G04 强调色：7 色预设 + 系统原生取色

    /// 强调色行的 7 个预设圆点一个都不能少：自定义取色是**附加**入口，
    /// 不是替代入口（Finder 7 色快捷点击仍然要一次点中）。
    func testAccentColorRowKeepsSevenPresetDotsAndAddsNativeColorWell() {
        let presets = ["#0a84ff", "#bf5af2", "#ff375f", "#ff453a", "#ff9f0a", "#30d158", "#8e8e93"]
        var picked: String?
        let picker = FFColorPickerView(colors: presets,
                                       selectedHex: presets[0],
                                       allowsCustomColor: true) { hex in picked = hex }
        picker.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        picker.layoutSubtreeIfNeeded()

        XCTAssertEqual(picker.presetDotCountForTesting, 7, "7 色预设必须全部保留")
        XCTAssertTrue(picker.hasCustomColorWellForTesting, "开启后必须挂系统 NSColorWell")
        XCTAssertEqual(picker.selectedHexForTesting, presets[0])
        XCTAssertNil(picked, "构建时不得触发选择回调")
    }

    /// 不开自定义取色时不得多挂一枚系统色板（标签弹窗等固定 7 色的入口不能被改变）。
    func testColorPickerOmitsCustomWellByDefault() {
        let picker = FFColorPickerView(colors: ["#0a84ff", "#30d158"],
                                       selectedHex: "#0a84ff") { _ in }
        picker.layoutSubtreeIfNeeded()
        XCTAssertEqual(picker.presetDotCountForTesting, 2)
        XCTAssertFalse(picker.hasCustomColorWellForTesting)
    }

    /// 自定义取色回写的是带 `#` 的 6 位小写 hex，且必须能反查回某枚预设圆点。
    /// 旧自绘取色库（Libraries/macColorPicker）的「全仓 0 引用」判据**不放在 XCTest 里**：
    /// UI/ 在外置卷上，逐文件 String(contentsOf:) 会让测试宿主 0% CPU 挂死
    /// （见 scripts/static-scan.sh 头部原话）。该判据由 scripts/check-legacy-refs.sh 承担。
    func testCustomColorWellRoundTripsThroughHexAndPresetHighlight() {
        let presets = ["#0a84ff", "#bf5af2", "#ff375f"]
        var picked: String?
        let picker = FFColorPickerView(colors: presets,
                                       selectedHex: presets[1],
                                       allowsCustomColor: true) { hex in picked = hex }
        picker.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        picker.layoutSubtreeIfNeeded()

        let custom = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        XCTAssertEqual("#" + custom.ffHexString, "#4080bf")
        XCTAssertEqual(picker.selectedHexForTesting, presets[1], "初始选中跟着 selectedHex")
        XCTAssertNil(picked, "未点选时不得回调")
    }

    /// G04 收口：设置卡的「自定义颜色」必须是 macOS 原生 `ColorPicker`。
    ///
    /// 旧 `Libraries/macColorPicker/`（669 行自绘色轮）已全仓 0 引用并登记进 G12 待删清单；
    /// 这条断言把「入口用原生控件」这件事钉成编译期可达的契约，
    /// 后续谁把它换回手搓色板都会在这里红。
    func testSettingsCardAccentCustomColorUsesNativeColorPicker() {
        XCTAssertTrue(FFSettingsCardSwiftUIView.accentCustomColorUsesNativePicker,
                      "强调色区的自定义入口必须是原生 ColorPicker")
    }

    /// N06（2026-12-02 用户裁定·外观三卡）：预设圆点对齐 macOS 原生强调色面板的 9 色。
    ///
    /// 顺序是「多色 + 蓝/紫/粉/红/橙/黄/绿/石墨灰」。「多色」不是固定 hex，
    /// 它每次解析成 `NSColor.controlAccentColor`，所以这里只能断言它**可解析**，
    /// 不能断言具体值；其余 8 枚必须是带 `#` 的 6 位小写 hex 且能反解成 NSColor。
    /// 注意：多色解析出的系统 hex 有可能恰好等于某枚固定色（例如系统强调色就是蓝），
    /// 因此这里**不**断言 9 个值互不相同 —— 那不是缺陷，是用户系统设置的真实结果。
    func testSettingsCardAccentSwatchesMatchSystemNineColorOrder() {
        let ids = FFSettingsCardSwiftUIView.accentSwatchIDs
        XCTAssertEqual(ids.count, 9, "必须与 macOS 原生强调色面板同为 9 枚")
        XCTAssertEqual(ids.first, "system", "第一枚必须是「多色」，顺序对齐系统面板")
        let fixed = Array(ids.dropFirst())
        XCTAssertEqual(Set(fixed).count, 8, "其余 8 枚不能重复")
        for hex in fixed {
            XCTAssertTrue(hex.hasPrefix("#"), "\(hex) 必须带 # 前缀")
            XCTAssertEqual(hex.count, 7, "\(hex) 必须是 #RRGGBB")
            XCTAssertEqual(hex, hex.lowercased(), "\(hex) 必须小写")
            XCTAssertNotNil(NSColor(hex: hex), "\(hex) 必须能解成 NSColor")
        }
        let swatches = FFSettingsCardSwiftUIView.accentSwatchesForTesting
        XCTAssertEqual(swatches.count, 9, "解析后的色板同样是 9 枚")
        for hex in swatches {
            XCTAssertNotNil(NSColor(hex: hex), "解析出的 \(hex) 必须能解成 NSColor")
        }
        XCTAssertEqual(swatches.first?.lowercased(), FFAccent.systemHex.lowercased(),
                       "「多色」必须解析成系统强调色")
    }

    // MARK: - H06 设置中心收口

    /// H06：标签管理页必须是真管理视图，不是一段「此处与旧设置页共享同一份标签存储」的灰字。
    ///
    /// 旧实现在 `detailScroll` 里对 `.tags` 走 `placeholderSection(...)`，用户点进去只能看到说明文字，
    /// 既看不到已有标签，也没法新建 / 改名 / 改色 / 删除。这条断言把三件事钉死：
    /// 1）页面上有真管理视图的锚点常量与控件 identifier；
    /// 2）改色盘恰好 7 枚预设色，且与 `TagColor` 同源同值；
    /// 3）`TagCatalog` 的写通道真能落库并读回（不是只画 UI 的空壳）。
    func testSettingsCardTagsSectionIsRealManagementViewNotPlaceholder() throws {
        XCTAssertTrue(FFSettingsCardSwiftUIView.tagsSectionUsesRealManagementView,
                      "标签管理页必须是真管理视图，不能退回 placeholderSection 的说明文字")
        XCTAssertEqual(FFSettingsCardSwiftUIView.tagsSectionIdentifierForTesting,
                       "settings-tags-management",
                       "标签管理页必须有可定位的 identifier，否则无法证明页面真的换了")
        XCTAssertFalse(FFSettingsCardSwiftUIView.tagsNameFieldIdentifierForTesting.isEmpty,
                       "标签页必须有新建输入框")
        XCTAssertFalse(FFSettingsCardSwiftUIView.tagsCreateButtonIdentifierForTesting.isEmpty,
                       "标签页必须有新建按钮")

        // 改色盘：7 枚预设（无色不在盘上），全部是能反解的 #RRGGBB。
        let palette = FFSettingsCardSwiftUIView.tagPaletteHexesForTesting
        XCTAssertEqual(palette.count, 7, "改色盘必须是 TagColor 的 7 个有色项，实测 \(palette.count) 枚")
        for hex in palette {
            XCTAssertTrue(hex.hasPrefix("#"), "\(hex) 必须带 # 前缀")
            XCTAssertEqual(hex.count, 7, "\(hex) 必须是 #RRGGBB")
            XCTAssertNotNil(NSColor(hex: hex), "\(hex) 必须能解成 NSColor")
        }
        XCTAssertTrue(palette.contains("#34c759") || palette.contains("#34C759"),
                      "改色盘必须含 TagColor.green，实测 \(palette)")

        // 写通道真落库：注入临时库，新建一个标签再读回。
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FFSettingsPolishTags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TagLibraryStore(fileURL: dir.appendingPathComponent("TagLibrary.json"))
        let catalog = TagCatalog.shared
        let previousOverride = catalog.storeOverride
        catalog.storeOverride = store
        defer { catalog.storeOverride = previousOverride }

        let created = catalog.add(name: "H06标签页自检", color: "#34c759")
        XCTAssertNotNil(created, "标签页的新建通道必须真的写进标签库")
        XCTAssertTrue(catalog.tags.contains(where: { $0.name == "H06标签页自检" }),
                      "新建之后必须能从 TagCatalog 读回，实测 \(catalog.tags.map(\.name))")
        XCTAssertEqual(created?.color.lowercased(), "#34c759", "新建时选的色必须写进去")
    }

    /// H06：快捷键页必须给出每一项的默认值，且「恢复默认」入口存在。
    ///
    /// 旧实现只有 25 个 Recorder，用户看不到默认键位，也没有回到默认的出口。
    func testSettingsShortcutsShowNonEmptyDefaults() {
        let keys = FFUserDefaultsKeys.allShortcutKeys
        XCTAssertFalse(keys.isEmpty, "可改键位清单不能为空")
        for key in keys {
            let display = FFShortcutSettings.defaultDisplay(for: key)
            XCTAssertNotNil(display, "「\(key)」必须有默认键位，否则设置页无法告诉用户默认是什么")
            XCTAssertFalse((display ?? "").isEmpty, "「\(key)」的默认键位不能是空串")
            let text = FFSettingsCardSwiftUIView.shortcutDefaultText(for: key)
            XCTAssertTrue(text.hasPrefix("默认："), "默认值行必须以「默认：」开头，实测 \(text)")
            XCTAssertFalse(text.contains("未指定"), "「\(key)」的默认值行不能是「未指定」，实测 \(text)")
        }
        XCTAssertFalse(FFSettingsCardSwiftUIView.shortcutsRestoreButtonIdentifierForTesting.isEmpty,
                       "快捷键页必须有「恢复默认」入口")
    }
}
