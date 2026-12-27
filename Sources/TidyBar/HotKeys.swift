import AppKit
import Carbon.HIToolbox
import SwiftUI
import TidyCore

@MainActor
final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &id)
                let keys = Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue()
                MainActor.assumeIsolated { keys.actions[id.id]?() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func set(_ keys: [(KeyCombo, () -> Void)]) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
        for (index, (combo, action)) in keys.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(
                combo.keyCode, combo.modifiers, EventHotKeyID(signature: 0x5444_5942, id: id),
                GetApplicationEventTarget(), 0, &ref)
            guard result == noErr, let ref else {
                log.error("shortcut \(combo.label, privacy: .public) refused: \(result)")
                continue
            }
            refs.append(ref)
            actions[id] = action
        }
        if !keys.isEmpty { log.info("shortcuts registered: \(self.refs.count) of \(keys.count)") }
    }
}

extension KeyCombo {
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isFunctionKey = event.keyCode >= 96 && event.keyCode <= 122 && event.specialKey != nil
        guard !flags.intersection([.command, .option, .control]).isEmpty || isFunctionKey else { return nil }
        var carbon = 0
        var text = ""
        if flags.contains(.control) { carbon |= controlKey; text += "⌃" }
        if flags.contains(.option) { carbon |= optionKey; text += "⌥" }
        if flags.contains(.shift) { carbon |= shiftKey; text += "⇧" }
        if flags.contains(.command) { carbon |= cmdKey; text += "⌘" }
        let special: [Int: String] = [
            kVK_Space: L("key.space"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←",
            kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3",
            kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
            kVK_F11: "F11", kVK_F12: "F12",
        ]
        text += special[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(carbon), label: text)
    }
}

/// Click, then press the keys. Escape cancels, Delete clears.
struct HotKeyField: View {
    @Binding var combo: KeyCombo?
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(monitor != nil ? L("Tuşlara bas…") : combo?.label ?? L("Kısayol ata")) {
                monitor == nil ? record() : stop()
            }
            .frame(minWidth: 110)
            if combo != nil {
                Button("Sil", systemImage: "xmark.circle.fill") { combo = nil }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if event.keyCode == UInt16(kVK_Delete), event.modifierFlags.isDisjoint(with: [.command, .option]) {
                combo = nil
                stop()
            } else if let new = KeyCombo(event) {
                combo = new
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
