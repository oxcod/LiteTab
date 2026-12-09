import AppKit
import CoreGraphics
import Foundation

@MainActor
final class SwitcherController: HotkeyTapDelegate {
    private let windowList = WindowList()
    private let thumbnailService = ThumbnailService()
    private let panel = SwitcherPanel()

    private(set) var isActive: Bool = false
    private var windows: [WindowInfo] = []
    private var selectedIndex: Int = 0
    private var showTimer: Timer?
    private var sessionID: UInt64 = 0
    private var warmWorkItem: DispatchWorkItem?
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        panel.onHoverIndex = { [weak self] idx in
            guard let self = self, self.isActive, idx >= 0, idx < self.windows.count else { return }
            self.selectedIndex = idx
            self.panel.updateSelection(index: idx)
        }
        panel.onClickIndex = { [weak self] idx in
            guard let self = self, self.isActive, idx >= 0, idx < self.windows.count else { return }
            self.selectedIndex = idx
            self.commit()
        }

        let nc = NSWorkspace.shared.notificationCenter

        let actObs = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            Task { @MainActor [weak self] in
                self?.scheduleCacheWarm(for: pid)
            }
        }

        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                Task { @MainActor [weak self] in
                    self?.windowList.refreshAXIndex(pids: [pid])
                }
            }
        }

        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            Task { @MainActor [weak self] in
                self?.windowList.removeApp(pid: pid)
            }
        }

        workspaceObservers = [actObs, launchObs, termObs]

        windowList.refreshAXIndex()
    }

    private func scheduleCacheWarm(for pid: pid_t) {
        warmWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isActive else { return }
                self.windowList.refreshAXIndex(pids: [pid]) { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self = self, !self.isActive else { return }
                        let wins = Array(self.windowList.snapshot(filterPID: pid).filter { $0.isOnScreen }.prefix(3))
                        guard !wins.isEmpty else { return }
                        self.thumbnailService.warmCache(
                            windows: wins,
                            maxPointSize: self.panel.currentThumbPointSize,
                            scale: NSScreen.main?.backingScaleFactor ?? 2.0
                        )
                    }
                }
            }
        }
        warmWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    func start(mode: SwitchMode, reverse: Bool) {
        sessionID &+= 1
        let currentSession = sessionID

        let filterPID: pid_t? = (mode == .currentApp)
            ? NSWorkspace.shared.frontmostApplication?.processIdentifier
            : nil

        let snapshot = windowList.snapshot(filterPID: filterPID)
        guard !snapshot.isEmpty else {
            return
        }

        isActive = true
        windows = snapshot
        selectedIndex = reverse ? (windows.count - 1) : (windows.count > 1 ? 1 : 0)

        panel.configure(
            windows: windows,
            selectedIndex: selectedIndex,
            cachedImage: { [weak self] wid in
                self?.thumbnailService.cachedImage(for: wid)
            }
        )

        thumbnailService.refresh(
            windows: windows,
            maxPointSize: panel.currentThumbPointSize,
            scale: panel.currentBackingScale,
            onImage: { [weak self] wid, img in
                guard let self = self, self.isActive, self.sessionID == currentSession else { return }
                self.panel.updateThumbnail(windowID: wid, image: img)
            }
        )

        windowList.refreshAXIndex { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.isActive, self.sessionID == currentSession else { return }
                let updated = self.windowList.snapshot(filterPID: filterPID)
                guard !updated.isEmpty else { return }
                let oldIDs = self.windows.map { $0.id }
                let newIDs = updated.map { $0.id }
                guard oldIDs != newIDs else { return }

                let selectedID: CGWindowID? = (self.selectedIndex >= 0 && self.selectedIndex < self.windows.count)
                    ? self.windows[self.selectedIndex].id
                    : nil
                self.windows = updated
                if let sid = selectedID, let idx = updated.firstIndex(where: { $0.id == sid }) {
                    self.selectedIndex = idx
                } else {
                    self.selectedIndex = min(self.selectedIndex, updated.count - 1)
                }

                self.panel.configure(
                    windows: self.windows,
                    selectedIndex: self.selectedIndex,
                    cachedImage: { [weak self] wid in
                        self?.thumbnailService.cachedImage(for: wid)
                    }
                )
                self.thumbnailService.refresh(
                    windows: self.windows,
                    maxPointSize: self.panel.currentThumbPointSize,
                    scale: self.panel.currentBackingScale,
                    onImage: { [weak self] wid, img in
                        guard let self = self, self.isActive, self.sessionID == currentSession else { return }
                        self.panel.updateThumbnail(windowID: wid, image: img)
                    }
                )
            }
        }

        showTimer?.invalidate()
        showTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isActive, self.sessionID == currentSession else { return }
                self.panel.orderFrontRegardless()
            }
        }
    }

    func step(_ delta: Int) {
        guard isActive, !windows.isEmpty else { return }
        let count = windows.count
        selectedIndex = ((selectedIndex + delta) % count + count) % count
        panel.updateSelection(index: selectedIndex)
    }

    func move(direction: MoveDirection) {
        guard isActive, !windows.isEmpty else { return }
        let count = windows.count
        let cols = max(1, panel.currentColumns)

        switch direction {
        case .left:
            selectedIndex = (selectedIndex - 1 + count) % count
        case .right:
            selectedIndex = (selectedIndex + 1) % count
        case .up:
            if selectedIndex - cols >= 0 {
                selectedIndex -= cols
            }
        case .down:
            if selectedIndex + cols < count {
                selectedIndex += cols
            }
        }
        panel.updateSelection(index: selectedIndex)
    }

    func commit() {
        guard isActive else { return }
        let target: WindowInfo? = (selectedIndex >= 0 && selectedIndex < windows.count)
            ? windows[selectedIndex]
            : nil
        teardown()
        if let target = target {
            WindowActivator.shared.focus(target)
        }
    }

    func cancel() {
        guard isActive else { return }
        teardown()
    }

    private func teardown() {
        showTimer?.invalidate()
        showTimer = nil
        thumbnailService.cancel()
        panel.orderOut(nil)
        isActive = false
        windows.removeAll(keepingCapacity: true)
        selectedIndex = 0
        sessionID &+= 1
    }
}
