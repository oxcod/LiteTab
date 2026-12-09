import CoreGraphics
import Foundation

enum SwitchMode {
    case all
    case currentApp
}

enum MoveDirection {
    case left
    case right
    case up
    case down
}

@MainActor
protocol HotkeyTapDelegate: AnyObject {
    var isActive: Bool { get }
    func start(mode: SwitchMode, reverse: Bool)
    func step(_ delta: Int)
    func move(direction: MoveDirection)
    func commit()
    func cancel()
}

final class HotkeyTap {
    private static let keyTab: Int64 = 48
    private static let keyGrave: Int64 = 50
    private static let keyEscape: Int64 = 53
    private static let keyReturn: Int64 = 36
    private static let keyKeypadEnter: Int64 = 76
    private static let keyLeft: Int64 = 123
    private static let keyRight: Int64 = 124
    private static let keyDown: Int64 = 125
    private static let keyUp: Int64 = 126

    private weak var delegate: HotkeyTapDelegate?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    var isRunning: Bool {
        eventTap != nil
    }

    init(delegate: HotkeyTapDelegate) {
        self.delegate = delegate
    }

    @discardableResult
    func start() -> Bool {
        guard eventTap == nil else { return true }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let tapSelf = Unmanaged<HotkeyTap>.fromOpaque(refcon).takeUnretainedValue()
                return tapSelf.handleEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    deinit {
        stop()
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard let delegate = delegate else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags

        return MainActor.assumeIsolated {
            switch type {
            case .keyDown:
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let isOptionOnly = flags.contains(.maskAlternate)
                    && !flags.contains(.maskCommand)
                    && !flags.contains(.maskControl)

                if isOptionOnly && (keyCode == Self.keyTab || keyCode == Self.keyGrave) {
                    let shift = flags.contains(.maskShift)
                    if !delegate.isActive {
                        let mode: SwitchMode = (keyCode == Self.keyTab) ? .all : .currentApp
                        delegate.start(mode: mode, reverse: shift)
                    } else {
                        delegate.step(shift ? -1 : 1)
                    }
                    return nil
                }

                if delegate.isActive {
                    switch keyCode {
                    case Self.keyEscape:
                        delegate.cancel()
                        return nil
                    case Self.keyReturn, Self.keyKeypadEnter:
                        delegate.commit()
                        return nil
                    case Self.keyLeft:
                        delegate.move(direction: .left)
                        return nil
                    case Self.keyRight:
                        delegate.move(direction: .right)
                        return nil
                    case Self.keyDown:
                        delegate.move(direction: .down)
                        return nil
                    case Self.keyUp:
                        delegate.move(direction: .up)
                        return nil
                    default:
                        break
                    }
                }

            case .keyUp:
                if delegate.isActive {
                    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                    if keyCode == Self.keyTab || keyCode == Self.keyGrave {
                        return nil
                    }
                }

            case .flagsChanged:
                if delegate.isActive && !flags.contains(.maskAlternate) {
                    delegate.commit()
                }

            default:
                break
            }

            return Unmanaged.passUnretained(event)
        }
    }
}
