import AppKit
import Carbon.HIToolbox

/// どのアプリを使っていても効く、グローバルホットキー（Carbon の RegisterEventHotKey）。
/// この方式は、アクセシビリティなどの許可がいらない。
final class GlobalHotKey: @unchecked Sendable {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @Sendable () -> Void

    /// 既定は ⌃⌥Space。登録に失敗（他のアプリが使用中など）したら nil。
    init?(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(controlKey | optionKey), action: @escaping @Sendable () -> Void) {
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
