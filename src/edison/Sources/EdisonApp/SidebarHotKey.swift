import Carbon.HIToolbox

/// Registers only Control–Option–E. Carbon delivers the matching hot key
/// on the application event loop without monitoring other keyboard input.
@MainActor
final class SidebarHotKey {
    private static let identifier = EventHotKeyID(signature: 0x4544534E, id: 1) // EDSN
    private static weak var owner: SidebarHotKey?
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (@MainActor () -> Void)?

    func register(action: @escaping @MainActor () -> Void) -> Bool {
        if key != nil {
            self.action = action
            return true
        }
        guard Self.owner == nil, let target = GetApplicationEventTarget() else { return false }
        var registration: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_E), UInt32(controlKey | optionKey), Self.identifier,
            target, OptionBits(kEventHotKeyExclusive), &registration
        )
        guard status == noErr, let registration else { return false }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        var eventHandler: EventHandlerRef?
        let installed = InstallEventHandler(target, { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
            else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                guard id.signature == SidebarHotKey.identifier.signature,
                      id.id == SidebarHotKey.identifier.id,
                      let action = SidebarHotKey.owner?.action else { return OSStatus(eventNotHandledErr) }
                action()
                return noErr
            }
        }, 1, &eventType, nil, &eventHandler)
        guard installed == noErr, let eventHandler else {
            UnregisterEventHotKey(registration)
            return false
        }
        key = registration
        handler = eventHandler
        Self.owner = self
        self.action = action
        return true
    }

    func unregister() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
        action = nil
        if Self.owner === self { Self.owner = nil }
    }

    isolated deinit { unregister() }
}
