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
    let isOnScreen: Bool
    let ax: AXUIElement?
}

struct AXEntry {
    let id: CGWindowID
    let pid: pid_t
    let ax: AXUIElement
    let isMinimized: Bool
    let title: String
}

final class WindowList {
    private var iconCache: [pid_t: NSImage] = [:]
    private let slowQueue = DispatchQueue(label: "com.pkq.LiteTab.axIndex", qos: .userInitiated)
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private(set) var axIndex: [CGWindowID: AXEntry] = [:]
    private var scannedPIDs = Set<pid_t>()
    private var scanInFlight = false
    private var pendingFullScan = false
    private var pendingCompletions: [() -> Void] = []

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

    func removeApp(pid: pid_t) {
        axIndex = axIndex.filter { $0.value.pid != pid }
        scannedPIDs.remove(pid)
        iconCache.removeValue(forKey: pid)
    }

    func refreshAXIndex(pids: [pid_t]? = nil, completion: (() -> Void)? = nil) {
        guard AXIsProcessTrusted() else {
            completion?()
            return
        }

        let isFullScan = (pids == nil)
        if isFullScan {
            if scanInFlight {
                pendingFullScan = true
                if let completion = completion {
                    pendingCompletions.append(completion)
                }
                return
            }
            scanInFlight = true
            if let completion = completion {
                pendingCompletions.append(completion)
            }
        }

        let targetPIDs: [pid_t]
        if let pids = pids {
            targetPIDs = pids.filter { $0 != ownPID }
        } else {
            targetPIDs = NSWorkspace.shared.runningApplications.compactMap { app in
                let pid = app.processIdentifier
                guard pid != ownPID, app.activationPolicy == .regular else { return nil }
                return pid
            }
        }

        if targetPIDs.isEmpty {
            if isFullScan {
                finishFullScan()
            } else {
                completion?()
            }
            return
        }

        slowQueue.async { [weak self] in
            let lock = NSLock()
            var perAppResults = [[AXEntry]](repeating: [], count: targetPIDs.count)

            DispatchQueue.concurrentPerform(iterations: targetPIDs.count) { idx in
                let pid = targetPIDs[idx]
                let appElem = AXUIElementCreateApplication(pid)
                AXHelpers.setMessagingTimeout(appElem, seconds: 0.1)

                var entries: [AXEntry] = []
                for win in AXHelpers.copyWindows(of: appElem) {
                    guard let wid = AXHelpers.windowID(of: win) else { continue }
                    let subrole = AXHelpers.copyString(win, kAXSubroleAttribute)
                    guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else {
                        continue
                    }
                    let minimized = AXHelpers.isMinimized(win)
                    let title = AXHelpers.copyTitle(of: win) ?? ""
                    entries.append(AXEntry(
                        id: wid,
                        pid: pid,
                        ax: win,
                        isMinimized: minimized,
                        title: title
                    ))
                }

                lock.lock()
                perAppResults[idx] = entries
                lock.unlock()
            }

            DispatchQueue.main.async {
                guard let self = self else { return }

                let scannedSet = Set(targetPIDs)
                if isFullScan {
                    // Replace index for all scanned apps, and drop terminated apps not in targetPIDs
                    let runningSet = Set(NSWorkspace.shared.runningApplications.map { $0.processIdentifier })
                    self.axIndex = self.axIndex.filter { !scannedSet.contains($0.value.pid) && runningSet.contains($0.value.pid) }
                } else {
                    self.axIndex = self.axIndex.filter { !scannedSet.contains($0.value.pid) }
                }

                for entries in perAppResults {
                    for entry in entries {
                        self.axIndex[entry.id] = entry
                    }
                }
                self.scannedPIDs.formUnion(scannedSet)

                if isFullScan {
                    self.finishFullScan()
                } else {
                    completion?()
                }
            }
        }
    }

    private func finishFullScan() {
        scanInFlight = false
        if pendingFullScan {
            pendingFullScan = false
            refreshAXIndex(pids: nil, completion: nil)
            return
        }
        let callbacks = pendingCompletions
        pendingCompletions.removeAll()
        for cb in callbacks {
            cb()
        }
    }

    func snapshot(filterPID: pid_t? = nil) -> [WindowInfo] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [WindowInfo] = []
        var seenIDs = Set<CGWindowID>()
        var appLookup: [pid_t: NSRunningApplication?] = [:]

        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let widNum = entry[kCGWindowNumber as String] as? UInt32 else { continue }
            let wid = CGWindowID(widNum)
            guard !seenIDs.contains(wid) else { continue }

            guard let pidNum = entry[kCGWindowOwnerPID as String] as? Int32 else { continue }
            let pid = pid_t(pidNum)
            guard pid != ownPID else { continue }
            if let filterPID = filterPID, pid != filterPID { continue }

            let app: NSRunningApplication?
            if let cached = appLookup[pid] {
                app = cached
            } else {
                let resolved = NSRunningApplication(processIdentifier: pid)
                appLookup[pid] = resolved
                app = resolved
            }
            guard let app = app, app.activationPolicy == .regular else { continue }

            let isOnscreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 0
            let bounds: CGRect
            if let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
               let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) {
                bounds = rect
            } else {
                bounds = .zero
            }

            let axEntry = axIndex[wid]
            let isFallbackValid = isOnscreen && alpha > 0 && bounds.width >= 60 && bounds.height >= 60
            guard axEntry != nil || isFallbackValid else { continue }

            seenIDs.insert(wid)

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let appName = app.localizedName ?? ownerName
            let cgTitle = (entry[kCGWindowName as String] as? String) ?? ""
            let axTitle = axEntry?.title ?? ""
            let title: String
            if !cgTitle.isEmpty {
                title = cgTitle
            } else if !axTitle.isEmpty {
                title = axTitle
            } else {
                title = appName
            }

            result.append(WindowInfo(
                id: wid,
                pid: pid,
                appName: appName,
                title: title,
                icon: cachedIcon(for: app),
                frame: bounds,
                isMinimized: axEntry?.isMinimized ?? false,
                isHidden: app.isHidden,
                isOnScreen: isOnscreen,
                ax: axEntry?.ax
            ))
        }

        if iconCache.count > 64 {
            let runningPIDs = Set(NSWorkspace.shared.runningApplications.map { $0.processIdentifier })
            iconCache = iconCache.filter { runningPIDs.contains($0.key) }
        }

        return result
    }
}
