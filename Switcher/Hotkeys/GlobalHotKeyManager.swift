import Carbon
import Foundation

@MainActor
final class GlobalHotKeyManager {
    var onHotKeyPressed: (() -> Void)?

    private final class Registration: @unchecked Sendable {
        var hotKeyRef: EventHotKeyRef?
        var eventHandlerRef: EventHandlerRef?

        deinit {
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
            }
            if let eventHandlerRef {
                RemoveEventHandler(eventHandlerRef)
            }
        }
    }

    private var registration = Registration()
    private let hotKeyID = EventHotKeyID(signature: 0x5357_4350, id: 1) // 'SWCP'

    func register(shortcut: KeyboardShortcutConfig) {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var installedHandler: EventHandlerRef?
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonCallback,
            1,
            &eventType,
            refcon,
            &installedHandler
        )
        guard handlerStatus == noErr else { return }
        registration.eventHandlerRef = installedHandler

        var newHotKeyRef: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newHotKeyRef
        )
        if registerStatus == noErr {
            registration.hotKeyRef = newHotKeyRef
        }
    }

    func unregister() {
        registration = Registration()
    }

    private static let carbonCallback: EventHandlerUPP = { _, event, userData in
        guard let userData, let event else { return OSStatus(eventNotHandledErr) }

        var firedID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &firedID
        )
        guard status == noErr else { return status }

        let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
        if firedID.signature == manager.hotKeyID.signature && firedID.id == manager.hotKeyID.id {
            DispatchQueue.main.async {
                manager.onHotKeyPressed?()
            }
            return noErr
        }
        return OSStatus(eventNotHandledErr)
    }
}
