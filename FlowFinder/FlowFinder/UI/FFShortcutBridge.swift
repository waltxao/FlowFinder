import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts

// FFShortcutBridge.swift — G08：用 KeyboardShortcuts 接管快捷键录制与存储。
//
// 背景：设置页原来有一套手搓的 ShortcutRecorderView（keyDown 捕 keyCode → 自造
// 「⌘⇧N」字符串 → 写 UserDefaults）。三个真问题：
//   1) 键位展示与真实触发是两套映射（MainMenu.parseShortcut 与 ShortcutCenter.parse
//      各自解析同一个字符串），任何一处漏改就静默失配；
//   2) 系统保留键 / 菜单已占用键没有统一校验，冲突只在本 App 的 shortcut_* 里查；
//   3) F 键与空格键各写各的别名（「空格键」/「space」），跨语言不一致。
//
// 现在：捕获、存储、系统冲突校验全部交给 KeyboardShortcuts.RecorderCocoa；
// 本文件只负责两件桥接工作：
//   · 把旧 shortcut_* 字符串迁移成 KeyboardShortcuts 的存储格式（不丢用户旧配置）；
//   · 把新录的键位回写成旧的 display 字符串，让 MainMenu / ShortcutCenter 这两个
//     既有消费方零改动继续工作。

extension KeyboardShortcuts.Name {
    /// 存储键 → KeyboardShortcuts 名字（统一 ff. 前缀，避免与其它库撞名）。
    static func ff(_ storageKey: String) -> KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("ff." + storageKey)
    }
}

enum FFShortcutBridge {

    /// 迁移标记：迁移过一次就不再覆盖用户后来用新录制器设的键位。
    static let migrationFlagKey = "keyboard_shortcuts_migrated_v1"

    // MARK: - display 字符串 <-> Shortcut

    /// 旧格式 display 字符串（设置页 / 菜单消费的格式）→ Shortcut。
    /// 无法解析（例如空白或乱码）返回 nil，调用方保持「未设置」。
    static func shortcut(fromLegacyDisplay display: String) -> KeyboardShortcuts.Shortcut? {
        var flags: NSEvent.ModifierFlags = []
        var rest = Substring(display.trimmingCharacters(in: .whitespacesAndNewlines))
        while let first = rest.first {
            switch first {
            case "⌘": flags.insert(.command); rest = rest.dropFirst()
            case "⇧": flags.insert(.shift); rest = rest.dropFirst()
            case "⌥": flags.insert(.option); rest = rest.dropFirst()
            case "⌃": flags.insert(.control); rest = rest.dropFirst()
            default:
                guard let code = keyCode(for: String(rest)) else { return nil }
                return KeyboardShortcuts.Shortcut(KeyboardShortcuts.Key(rawValue: code), modifiers: flags)
            }
        }
        return nil
    }

    /// Shortcut → 旧格式 display 字符串（MainMenu / ShortcutCenter 认的那套写法）。
    @MainActor
    static func legacyDisplay(from shortcut: KeyboardShortcuts.Shortcut) -> String {
        // KeyboardShortcuts 会按当前语言本地化空格键（中文是「空格」），
        // 旧解析器只认「空格键」，所以空格单独回写旧写法。
        if shortcut.key == .space {
            return shortcut.modifiers.ks_symbolicRepresentation + "空格键"
        }
        return shortcut.description
    }

    // MARK: - 迁移

    /// 把每个 shortcut_* 的旧字符串搬进 KeyboardShortcuts 存储。
    /// 幂等：只在迁移标记不存在时执行一次；已用新录制器改过的键位不会被覆盖。
    @MainActor
    static func migrateLegacyShortcutsIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: migrationFlagKey) else { return }
        for storageKey in FFUserDefaultsKeys.allShortcutKeys {
            let name = KeyboardShortcuts.Name.ff(storageKey)
            guard KeyboardShortcuts.getShortcut(for: name) == nil else { continue }
            guard let legacy = defaults.string(forKey: storageKey),
                  let shortcut = shortcut(fromLegacyDisplay: legacy) else { continue }
            KeyboardShortcuts.setShortcut(shortcut, for: name)
        }
        defaults.set(true, forKey: migrationFlagKey)
    }

    /// 录制器回调：把新键位回写成旧 display 字符串（供 MainMenu / ShortcutCenter 消费）。
    @MainActor
    static func persistLegacyDisplay(_ shortcut: KeyboardShortcuts.Shortcut?,
                                     storageKey: String,
                                     defaults: UserDefaults = .standard) {
        if let shortcut {
            defaults.set(legacyDisplay(from: shortcut), forKey: storageKey)
        } else {
            defaults.removeObject(forKey: storageKey)
        }
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    // MARK: - 键名 → 键码

    /// 旧 display 的按键部分 → keyCode。
    static func keyCode(for token: String) -> Int? {
        switch token {
        case "空格键", "空格": return kVK_Space
        case "↩": return kVK_Return
        case "⌫": return kVK_Delete
        case "⎋": return kVK_Escape
        case "⇥": return kVK_Tab
        case "←": return kVK_LeftArrow
        case "→": return kVK_RightArrow
        case "↑": return kVK_UpArrow
        case "↓": return kVK_DownArrow
        default: break
        }
        if token.hasPrefix("F"), token.count > 1, let n = Int(token.dropFirst()), (1...20).contains(n) {
            return kVK_F1 + n - 1
        }
        guard token.count == 1 else { return nil }
        return ansiKeyCodes[token.uppercased()]
    }

    /// ANSI 美式键盘的字符 → keyCode（Carbon 常量）。
    private static let ansiKeyCodes: [String: Int] = [
        "A": kVK_ANSI_A, "S": kVK_ANSI_S, "D": kVK_ANSI_D, "F": kVK_ANSI_F,
        "H": kVK_ANSI_H, "G": kVK_ANSI_G, "Z": kVK_ANSI_Z, "X": kVK_ANSI_X,
        "C": kVK_ANSI_C, "V": kVK_ANSI_V, "B": kVK_ANSI_B, "Q": kVK_ANSI_Q,
        "W": kVK_ANSI_W, "E": kVK_ANSI_E, "R": kVK_ANSI_R, "Y": kVK_ANSI_Y,
        "T": kVK_ANSI_T, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
        "8": kVK_ANSI_8, "9": kVK_ANSI_9, "0": kVK_ANSI_0, "=": kVK_ANSI_Equal,
        "-": kVK_ANSI_Minus, "]": kVK_ANSI_RightBracket, "O": kVK_ANSI_O,
        "U": kVK_ANSI_U, "[": kVK_ANSI_LeftBracket, "I": kVK_ANSI_I,
        "P": kVK_ANSI_P, "L": kVK_ANSI_L, "J": kVK_ANSI_J, "'": kVK_ANSI_Quote,
        "K": kVK_ANSI_K, ";": kVK_ANSI_Semicolon, "\\": kVK_ANSI_Backslash,
        ",": kVK_ANSI_Comma, "/": kVK_ANSI_Slash, "N": kVK_ANSI_N,
        "M": kVK_ANSI_M, ".": kVK_ANSI_Period, "`": kVK_ANSI_Grave,
    ]
}

// MARK: - 快捷键录制控件（替代手搓 ShortcutRecorderView）

/// 设置页「快捷键」分区用的录制控件。
///
/// 旧实现是自绘 NSView + keyDown 捕 keyCode + 自己拼 display 字符串，
/// 既不知道系统保留键，也不知道主菜单已占用哪一组键。
/// 现在整块交给 `KeyboardShortcuts.RecorderCocoa`：它在录制期间会暂停快捷键派发、
/// 录制结束时依次校验「主菜单已占用 / 系统保留 / macOS 15 沙盒禁用 Option 单键」，
/// 被占用时直接弹中文提示而不是静默写进一个永远触发不了的键位。
final class FFShortcutRecorderView: NSView {

    private let storageKey: String
    private let recorder: KeyboardShortcuts.RecorderCocoa

    init(storageKey: String) {
        self.storageKey = storageKey
        let name = KeyboardShortcuts.Name.ff(storageKey)
        // onChange 只能在初始化器里给（它是 private let），且不能捕获 self ——
        // 但回调需要的 storageKey 是入参，先抠成局部常量即可。
        let key = storageKey
        self.recorder = KeyboardShortcuts.RecorderCocoa(for: name) { shortcut in
            FFShortcutBridge.persistLegacyDisplay(shortcut, storageKey: key)
        }
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("FFShortcutRecorderView 不支持 IB 初始化")
    }

    private func setupUI() {
        recorder.translatesAutoresizingMaskIntoConstraints = false
        recorder.setAccessibilityLabel(FFShortcutSettings.title(for: storageKey))
        addSubview(recorder)
        NSLayoutConstraint.activate([
            recorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            recorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            recorder.topAnchor.constraint(equalTo: topAnchor),
            recorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            recorder.widthAnchor.constraint(greaterThanOrEqualToConstant: 130),
        ])
    }

    // MARK: - 测试钩子

    var shortcutNameForTesting: String { recorder.shortcutName.rawValue }
    var displayedShortcutForTesting: String { recorder.stringValue }
    /// 用代码设一个键位，验证「录制 → 存储 → 回写旧 display」整条链。
    func recordForTesting(_ shortcut: KeyboardShortcuts.Shortcut?) {
        KeyboardShortcuts.setShortcut(shortcut, for: recorder.shortcutName)
        FFShortcutBridge.persistLegacyDisplay(shortcut, storageKey: storageKey)
    }
}
