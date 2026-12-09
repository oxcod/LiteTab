import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: SwitcherController?
    private var hotkeyTap: HotkeyTap?
    private var tapRetryTimer: Timer?
    private var statusItem: NSStatusItem?

    private var launchAtLoginItem: NSMenuItem?
    private var axStatusItem: NSMenuItem?
    private var screenStatusItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--selftest") {
            Task { @MainActor in
                await SelfTest.run()
                exit(0)
            }
            return
        }

        requestPermissionsIfNeeded()

        let controller = SwitcherController()
        self.controller = controller

        let tap = HotkeyTap(delegate: controller)
        self.hotkeyTap = tap
        if !tap.start() {
            tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
                Task { @MainActor [weak self] in
                    guard let self = self, let tap = self.hotkeyTap else {
                        timer.invalidate()
                        return
                    }
                    if tap.start() {
                        timer.invalidate()
                        self.tapRetryTimer = nil
                    }
                }
            }
        }

        setupStatusItem()
    }

    private func requestPermissionsIfNeeded() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let img = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "LiteTab")
            img?.isTemplate = true
            button.image = img
        }

        let menu = NSMenu()
        menu.delegate = self

        let launchItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        menu.addItem(launchItem)
        self.launchAtLoginItem = launchItem

        menu.addItem(.separator())

        let axItem = NSMenuItem(title: "辅助功能权限", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        axItem.target = self
        menu.addItem(axItem)
        self.axStatusItem = axItem

        let screenItem = NSMenuItem(title: "屏幕录制权限", action: #selector(openScreenCaptureSettings), keyEquivalent: "")
        screenItem.target = self
        menu.addItem(screenItem)
        self.screenStatusItem = screenItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
        refreshMenuState()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenuState()
    }

    private func refreshMenuState() {
        let loginEnabled = (SMAppService.mainApp.status == .enabled)
        launchAtLoginItem?.state = loginEnabled ? .on : .off

        let axOK = AXIsProcessTrusted()
        axStatusItem?.title = "辅助功能权限: \(axOK ? "✓" : "✗")"

        let screenOK = CGPreflightScreenCaptureAccess()
        screenStatusItem?.title = "屏幕录制权限: \(screenOK ? "✓" : "✗")"
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
        refreshMenuState()
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
