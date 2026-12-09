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
    private var activationObserver: NSObjectProtocol?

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

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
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
    }

    private func scheduleCacheWarm(for pid: pid_t) {
        warmWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isActive else { return }
                let wins = Array(self.windowList.fastSnapshot(filterPID: pid).prefix(3))
                guard !wins.isEmpty else { return }
                self.thumbnailService.warmCache(
                    windows: wins,
                    maxPointSize: self.panel.currentThumbPointSize,
                    scale: NSScreen.main?.backingScaleFactor ?? 2.0
                )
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

        let snapshot = windowList.fastSnapshot(filterPID: filterPID)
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

        let existingIDs = Set(windows.map { $0.id })
        windowList.slowScan(existingIDs: existingIDs, filterPID: filterPID) { [weak self] extras in
            guard let self = self, self.isActive, self.sessionID == currentSession, !extras.isEmpty else {
                return
            }
            self.windows.append(contentsOf: extras)
            self.panel.configure(
                windows: self.windows,
                selectedIndex: self.selectedIndex,
                cachedImage: { [weak self] wid in
                    self?.thumbnailService.cachedImage(for: wid)
                }
            )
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
