import AppKit
import Carbon.HIToolbox
import SmooshCore

enum Command: Equatable {
    case toggle, focus(Edge), swap(Edge), zoom, even, nextInStack, breakApart, undo, setup(Int)
}

/// Global shortcuts. The ones that only make sense with a frame are given back to other apps when there is none.
final class HotKeys {
    struct Key { let command: Command, code: Int, shift: Bool, needsFrame: Bool }

    static let all: [Key] = [
        Key(command: .toggle, code: kVK_ANSI_J, shift: false, needsFrame: false),
        Key(command: .undo, code: kVK_ANSI_Z, shift: false, needsFrame: false),
        Key(command: .focus(.left), code: kVK_LeftArrow, shift: false, needsFrame: true),
        Key(command: .focus(.right), code: kVK_RightArrow, shift: false, needsFrame: true),
        Key(command: .focus(.top), code: kVK_UpArrow, shift: false, needsFrame: true),
        Key(command: .focus(.bottom), code: kVK_DownArrow, shift: false, needsFrame: true),
        Key(command: .swap(.left), code: kVK_LeftArrow, shift: true, needsFrame: true),
        Key(command: .swap(.right), code: kVK_RightArrow, shift: true, needsFrame: true),
        Key(command: .swap(.top), code: kVK_UpArrow, shift: true, needsFrame: true),
        Key(command: .swap(.bottom), code: kVK_DownArrow, shift: true, needsFrame: true),
        Key(command: .zoom, code: kVK_Return, shift: false, needsFrame: true),
        Key(command: .even, code: kVK_ANSI_Equal, shift: false, needsFrame: true),
        Key(command: .nextInStack, code: kVK_Tab, shift: false, needsFrame: true),
        Key(command: .breakApart, code: kVK_Delete, shift: false, needsFrame: true),
    ] + [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5].enumerated().map {
        Key(command: .setup($0.offset), code: $0.element, shift: false, needsFrame: false)
    }

    var onCommand: ((Command) -> Void)?
    private var refs: [Int: EventHotKeyRef] = [:]

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(me!).takeUnretainedValue().onCommand?(HotKeys.all[Int(id.id)].command)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func update(hasFrame: Bool, setups: Int) {
        for (i, k) in HotKeys.all.enumerated() {
            var wanted = hasFrame || !k.needsFrame
            if case .setup(let n) = k.command { wanted = n < setups }
            if wanted, refs[i] == nil {
                var ref: EventHotKeyRef?
                let mods = controlKey | optionKey | (k.shift ? shiftKey : 0)
                let status = RegisterEventHotKey(UInt32(k.code), UInt32(mods), EventHotKeyID(signature: 0x534D_5348, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
                if status != noErr { NSLog("Smoosh could not register shortcut %d: %d", i, status) }
                refs[i] = ref
            } else if !wanted, let ref = refs.removeValue(forKey: i) { UnregisterEventHotKey(ref) }
        }
    }
}
