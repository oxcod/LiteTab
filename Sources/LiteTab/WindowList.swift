import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let icon: NSImage?
    let frame: CGRect
    let isMinimized: Bool
    let isHidden: Bool
    let ax: AXUIElement?
}

final class WindowList {
    private var iconCache: [pid_t: NSImage] = [:]
    private let slowQueue = DispatchQueue(label: "com.pkq.LiteTab.slowScan", qos: .userInitiated)
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private func cachedIcon(for app: NSRunningApplication) -> NSImage? {
        let pid = app.processIdentifier
        if let cached = iconCache[pid] {
            return cached
        }
        if let icon = app.icon {
            iconCache[pid] = icon
            return icon
        }
        return nil
    }

    func fastSnapshot(filterPID: pid_t? = nil) -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [WindowInfo] = []
        var seenIDs = Set<CGWindowID>()
        var activePIDs = Set<pid_t>()

        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = entry[kCGWindowAlpha as String] as? Double, alpha > 0 else { continue }
            guard let widNum = entry[kCGWindowNumber as String] as? UInt32 else { continue }
            let wid = CGWindowID(widNum)
            guard !seenIDs.contains(wid) else { continue }

            guard let pidNum = entry[kCGWindowOwnerPID as String] as? Int32 else { continue }
            let pid = pid_t(pidNum)
            guard pid != ownPID else { continue }
            if let filterPID = filterPID, pid != filterPID { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 60, bounds.height >= 60 else {
                continue
            }

            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else {
                continue
            }

            activePIDs.insert(pid)
            seenIDs.insert(wid)

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let appName = app.localizedName ?? ownerName
            let rawTitle = (entry[kCGWindowName as String] as? String) ?? ""
            let title = rawTitle.isEmpty ? appName : rawTitle
            let icon = cachedIcon(for: app)

            result.append(WindowInfo(
                id: wid,
                pid: pid,
                appName: appName,
                title: title,
                icon: icon,
                frame: bounds,
                isMinimized: false,
                isHidden: false,
                ax: nil
            ))
        }

        if iconCache.count > 64 {
            let runningPIDs = Set(NSWorkspace.shared.runningApplications.map { $0.processIdentifier })
            iconCache = iconCache.filter { runningPIDs.contains($0.key) }
        }

        return result
    }

    private struct AppSnapshot {
        let pid: pid_t
        let appName: String
        let isHidden: Bool
        let icon: NSImage?
    }

    func slowScan(existingIDs: Set<CGWindowID>, filterPID: pid_t? = nil, completion: @escaping ([WindowInfo]) -> Void) {
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        let apps: [AppSnapshot] = NSWorkspace.shared.runningApplications.compactMap { app in
            let pid = app.processIdentifier
            guard pid != ownPID, app.activationPolicy == .regular else { return nil }
            if let filterPID = filterPID, pid != filterPID { return nil }
            return AppSnapshot(
                pid: pid,
                appName: app.localizedName ?? "",
                isHidden: app.isHidden,
                icon: cachedIcon(for: app)
            )
        }

        slowQueue.async {
            var extras: [WindowInfo] = []
            var seen = existingIDs

            for app in apps {
                let appElem = AXUIElementCreateApplication(app.pid)
                AXHelpers.setMessagingTimeout(appElem)
                let axWindows = AXHelpers.copyWindows(of: appElem)
                for axWin in axWindows {
                    let minimized = AXHelpers.isMinimized(axWin)
                    guard minimized || app.isHidden else { continue }
                    guard let wid = AXHelpers.windowID(of: axWin), !seen.contains(wid) else { continue }
                    seen.insert(wid)

                    let rawTitle = AXHelpers.copyTitle(of: axWin) ?? ""
                    let title = rawTitle.isEmpty ? app.appName : rawTitle
                    let frame = AXHelpers.copyFrame(of: axWin)

                    extras.append(WindowInfo(
                        id: wid,
                        pid: app.pid,
                        appName: app.appName,
                        title: title,
                        icon: app.icon,
                        frame: frame,
                        isMinimized: minimized,
                        isHidden: app.isHidden,
                        ax: axWin
                    ))
                }
            }

            DispatchQueue.main.async {
                completion(extras)
            }
        }
    }
}
