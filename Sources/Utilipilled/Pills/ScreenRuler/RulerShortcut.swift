import AppKit
import Carbon

struct RulerShortcut: Codable, Equatable {
    let key: UInt32
    let modifiers: UInt32
    let label: String

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        let symbols: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
        ]
        let active = symbols.filter { flags.contains($0.0) }
        let keyName: String
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: keyName = "↩"
        case kVK_Space: keyName = "Space"
        case kVK_Tab: keyName = "⇥"
        case kVK_LeftArrow: keyName = "←"
        case kVK_RightArrow: keyName = "→"
        case kVK_UpArrow: keyName = "↑"
        case kVK_DownArrow: keyName = "↓"
        case kVK_Delete: keyName = "⌫"
        case kVK_ForwardDelete: keyName = "⌦"
        case kVK_Escape: return nil
        default:
            guard let character = event.charactersIgnoringModifiers?.uppercased(),
                  !character.isEmpty, character.unicodeScalars.allSatisfy({ $0.value < 0xf700 }) else { return nil }
            keyName = character
        }
        key = UInt32(event.keyCode)
        modifiers = active.reduce(0) { $0 | UInt32($1.1) }
        label = active.map(\.2).joined() + keyName
    }
}

final class RulerHotKey {
    private static let signature: OSType = 0x5550524C // UPRL
    private let defaults: UserDefaults
    private let preferenceKey = "screenRuler.globalShortcut"
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var activeID: UInt32 = 0
    private var held = false
    private(set) var shortcut: RulerShortcut?
    var onTrigger: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: preferenceKey),
           let saved = try? JSONDecoder().decode(RulerShortcut.self, from: data) {
            if register(saved) { shortcut = saved }
        }
    }

    @discardableResult func save(_ choice: RulerShortcut?) -> Bool {
        if let choice {
            if shortcut == choice { return true }
            guard register(choice), let data = try? JSONEncoder().encode(choice) else { return false }
            defaults.set(data, forKey: preferenceKey)
        } else {
            if let reference { UnregisterEventHotKey(reference) }
            reference = nil
            held = false
            defaults.removeObject(forKey: preferenceKey)
            if let handler { RemoveEventHandler(handler) }
            handler = nil
        }
        shortcut = choice
        return true
    }

    private func register(_ choice: RulerShortcut) -> Bool {
        if handler == nil {
            let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
            }
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                let owner = Unmanaged<RulerHotKey>.fromOpaque(context).takeUnretainedValue()
                guard result == noErr, hotKey.signature == RulerHotKey.signature, hotKey.id == owner.activeID else {
                    return OSStatus(eventNotHandledErr)
                }
                if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                    owner.held = false
                } else if !owner.held {
                    owner.held = true
                    DispatchQueue.main.async { [weak owner] in owner?.onTrigger?() }
                }
                return noErr
            }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard result == noErr else { return false }
        }
        let nextID = activeID == 1 ? UInt32(2) : UInt32(1)
        var candidate: EventHotKeyRef?
        let result = RegisterEventHotKey(choice.key, choice.modifiers,
                                         EventHotKeyID(signature: Self.signature, id: nextID),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &candidate)
        guard result == noErr, let candidate else {
            if reference == nil, let handler { RemoveEventHandler(handler); self.handler = nil }
            return false
        }
        if let reference { UnregisterEventHotKey(reference) }
        reference = candidate
        activeID = nextID
        held = false
        return true
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}

final class RulerShortcutField: NSTextField {
    private(set) var recorded: RulerShortcut?

    init(current: RulerShortcut?) {
        recorded = current
        super.init(frame: CGRect(x: 0, y: 0, width: 240, height: 26))
        isEditable = false
        isSelectable = false
        alignment = .center
        font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        stringValue = current?.label ?? "Press a shortcut"
        setAccessibilityLabel("ScreenMogged shortcut")
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if let shortcut = RulerShortcut(event: event) {
            recorded = shortcut
            stringValue = shortcut.label
        } else if [UInt16(kVK_Escape), UInt16(kVK_Return), UInt16(kVK_Tab), UInt16(kVK_ANSI_KeypadEnter)].contains(event.keyCode) {
            super.keyDown(with: event)
        } else {
            NSSound.beep()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let shortcut = RulerShortcut(event: event) else { return false }
        recorded = shortcut
        stringValue = shortcut.label
        return true
    }
}
