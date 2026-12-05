import AppKit
import Carbon.HIToolbox

/// どのアプリを使っていても効く、グローバルホットキー（Carbon の RegisterEventHotKey）。
/// この方式は、アクセシビリティなどの許可がいらない。
final class GlobalHotKey: @unchecked Sendable {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @Sendable () -> Void

    /// 既定は ⌃⇧Space。登録に失敗（他のアプリが使用中など）したら nil。
    init?(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(controlKey | shiftKey), action: @escaping @Sendable () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let st = InstallEventHandler(GetApplicationEventTarget(), { _, _, ud in
            guard let ud else { return noErr }
            Unmanaged<GlobalHotKey>.fromOpaque(ud).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, me, &handler)
        guard st == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x6175_6E21), id: 1)   // 'aun!'
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

extension GlobalHotKey {
    private static let keyCodes: [String: Int] = [
        "space": kVK_Space, "return": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape,
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]

    /// "ctrl+shift+space" のような指定を読む。修飾キーは ctrl / shift / cmd / opt。キーは space, a〜z, f1〜f12 など。
    static func parse(_ spec: String) -> (keyCode: UInt32, modifiers: UInt32)? {
        var mods: UInt32 = 0
        var key: UInt32?
        var isFunctionKey = false
        for part in spec.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "ctrl", "control": mods |= UInt32(controlKey)
            case "shift": mods |= UInt32(shiftKey)
            case "cmd", "command": mods |= UInt32(cmdKey)
            case "opt", "option", "alt": mods |= UInt32(optionKey)
            default:
                guard key == nil, let k = keyCodes[part] else { return nil }
                key = UInt32(k)
                isFunctionKey = part.hasPrefix("f") && part.count > 1 && part != "f"
            }
        }
        guard let key, mods != 0 || isFunctionKey else { return nil }   // 修飾キーなしは F キーだけ
        return (key, mods)
    }
}
