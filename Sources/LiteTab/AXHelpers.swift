import ApplicationServices
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

enum AXHelpers {
    static let defaultTimeout: Float = 0.15

    static func setMessagingTimeout(_ element: AXUIElement, seconds: Float = defaultTimeout) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        let err = _AXUIElementGetWindow(element, &wid)
        guard err == .success, wid != 0 else { return nil }
        return wid
    }

    static func copyWindows(of appElement: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let list = value as? [AXUIElement] else {
            return []
        }
        return list
    }

    static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success, let str = value as? String else {
            return nil
        }
        return str
    }

    static func copyTitle(of element: AXUIElement) -> String? {
        copyString(element, kAXTitleAttribute)
    }

    static func isMinimized(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value)
        guard err == .success, let num = value as? Bool else {
            return false
        }
        return num
    }

    @discardableResult
    static func setMinimized(_ element: AXUIElement, _ minimized: Bool) -> AXError {
        let cfBool: CFBoolean = minimized ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, cfBool)
    }

    static func copyFrame(of element: AXUIElement) -> CGRect {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        var origin = CGPoint.zero
        var size = CGSize.zero

        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
           let posVal = posRef,
           CFGetTypeID(posVal) == AXValueGetTypeID() {
            AXValueGetValue(posVal as! AXValue, .cgPoint, &origin)
        }
        if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let sizeVal = sizeRef,
           CFGetTypeID(sizeVal) == AXValueGetTypeID() {
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: origin, size: size)
    }

    static func axWindow(pid: pid_t, windowID: CGWindowID) -> AXUIElement? {
        let appElem = AXUIElementCreateApplication(pid)
        setMessagingTimeout(appElem)
        for win in copyWindows(of: appElem) {
            if self.windowID(of: win) == windowID {
                return win
            }
        }
        return nil
    }
}
