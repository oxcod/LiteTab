import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

struct PSN {
    var high: UInt32 = 0
    var low: UInt32 = 0
}

final class WindowActivator {
    static let shared = WindowActivator()

    private typealias SetFrontFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> Int32
    private typealias PostEventFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias GetProcessFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus

    private let setFrontProcess: SetFrontFn?
    private let postEventRecord: PostEventFn?
    private let getProcessForPID: GetProcessFn?

    var privateSymbolsAvailable: Bool {
        setFrontProcess != nil && postEventRecord != nil && getProcessForPID != nil
    }

    var symbolDiagnostics: String {
        "SetFront=\(setFrontProcess != nil), PostEvent=\(postEventRecord != nil), GetProcessForPID=\(getProcessForPID != nil)"
    }

    private init() {
        let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        if let handle = skyLight {
            if let sym = dlsym(handle, "_SLPSSetFrontProcessWithOptions") {
                setFrontProcess = unsafeBitCast(sym, to: SetFrontFn.self)
            } else {
                setFrontProcess = nil
            }
            if let sym = dlsym(handle, "SLPSPostEventRecordTo") {
                postEventRecord = unsafeBitCast(sym, to: PostEventFn.self)
            } else {
                postEventRecord = nil
            }
        } else {
            setFrontProcess = nil
            postEventRecord = nil
        }

        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        if let sym = dlsym(rtldDefault, "GetProcessForPID") {
            getProcessForPID = unsafeBitCast(sym, to: GetProcessFn.self)
        } else {
            getProcessForPID = nil
        }
    }

    func focus(_ window: WindowInfo) {
        let app = NSRunningApplication(processIdentifier: window.pid)
        if let app = app, app.isHidden {
            app.unhide()
        }

        let ax = window.ax ?? AXHelpers.axWindow(pid: window.pid, windowID: window.id)
        if let ax = ax, (window.isMinimized || AXHelpers.isMinimized(ax)) {
            AXHelpers.setMinimized(ax, false)
        }

        if let setFront = setFrontProcess,
           let postEvent = postEventRecord,
           let getPSN = getProcessForPID {
            var psn = PSN()
            let gotPSN = withUnsafeMutablePointer(to: &psn) { ptr -> Bool in
                getPSN(window.pid, UnsafeMutableRawPointer(ptr)) == noErr
            }
            if gotPSN {
                withUnsafeMutablePointer(to: &psn) { ptr in
                    let raw = UnsafeMutableRawPointer(ptr)
                    _ = setFront(raw, window.id, 0x200)
                    makeKeyWindow(psnRaw: raw, windowID: window.id, postEvent: postEvent)
                }
                if let ax = ax {
                    AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
                }
                return
            }
        }

        app?.activate()
        if let ax = ax {
            AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
        }
    }

    private func makeKeyWindow(psnRaw: UnsafeMutableRawPointer, windowID: CGWindowID, postEvent: PostEventFn) {
        var bytes = [UInt8](repeating: 0, count: 0xF8)
        bytes[0x04] = 0xF8
        bytes[0x3a] = 0x10

        var wid = windowID
        withUnsafeBytes(of: &wid) { src in
            bytes.withUnsafeMutableBytes { dst in
                if let base = dst.baseAddress, let srcBase = src.baseAddress {
                    base.advanced(by: 0x3c).copyMemory(from: srcBase, byteCount: 4)
                }
            }
        }

        for i in 0x20...0x2F {
            bytes[i] = 0xFF
        }

        bytes[0x08] = 0x01
        _ = postEvent(psnRaw, &bytes)

        bytes[0x08] = 0x02
        _ = postEvent(psnRaw, &bytes)
    }
}
