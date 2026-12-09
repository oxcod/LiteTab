import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

enum SelfTest {
    @MainActor
    static func run() async {
        print("=== LiteTab SelfTest ===")
        let axTrusted = AXIsProcessTrusted()
        let screenAccess = CGPreflightScreenCaptureAccess()
        print("Accessibility permission: \(axTrusted ? "GRANTED" : "DENIED")")
        print("Screen Recording permission: \(screenAccess ? "GRANTED" : "DENIED")")
        print("WindowActivator symbols: \(WindowActivator.shared.symbolDiagnostics)")

        let windowList = WindowList()
        let t0 = CFAbsoluteTimeGetCurrent()
        let fastWindows = windowList.fastSnapshot()
        let fastMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        print(String(format: "fastSnapshot: %d windows in %.2f ms", fastWindows.count, fastMs))

        let existingIDs = Set(fastWindows.map { $0.id })
        let tSlow = CFAbsoluteTimeGetCurrent()
        let slowWindows: [WindowInfo] = await withCheckedContinuation { cont in
            windowList.slowScan(existingIDs: existingIDs) { extras in
                cont.resume(returning: extras)
            }
        }
        let slowMs = (CFAbsoluteTimeGetCurrent() - tSlow) * 1000.0
        print(String(format: "slowScan: %d extra (minimized/hidden) windows in %.2f ms", slowWindows.count, slowMs))

        let thumbService = ThumbnailService()
        var captured: [CGWindowID: CGImage] = [:]
        var rejected = Set<CGWindowID>()
        let tCap = CFAbsoluteTimeGetCurrent()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            thumbService.refresh(
                windows: fastWindows,
                maxPointSize: CGSize(width: 230, height: 145),
                scale: NSScreen.main?.backingScaleFactor ?? 2.0,
                onImage: { wid, img in
                    captured[wid] = img
                },
                onRejected: { wid in
                    rejected.insert(wid)
                },
                onFinished: {
                    cont.resume()
                }
            )
        }
        let capMs = (CFAbsoluteTimeGetCurrent() - tCap) * 1000.0
        print(String(format: "Thumbnail capture total: %d/%d captured (%d rejected) in %.2f ms", captured.count, fastWindows.count, rejected.count, capMs))

        var blankCount = 0
        for win in fastWindows {
            if let img = captured[win.id] {
                let blank = isBlankImage(img)
                if blank { blankCount += 1 }
                print("  [wid=\(win.id)] \(win.appName) | \"\(win.title)\" -> \(img.width)x\(img.height) blank=\(blank)")
            } else if rejected.contains(win.id) {
                print("  [wid=\(win.id)] \(win.appName) | \"\(win.title)\" -> TILTED/rejected (Stage Manager)")
            } else {
                print("  [wid=\(win.id)] \(win.appName) | \"\(win.title)\" -> FAILED")
            }
        }
        for win in slowWindows {
            let tag = win.isMinimized ? "minimized" : "hidden"
            print("  [wid=\(win.id)] (\(tag)) \(win.appName) | \"\(win.title)\"")
        }

        if let rssMB = currentRSSMB() {
            print(String(format: "Current RSS: %.2f MB", rssMB))
        } else {
            print("Current RSS: unavailable")
        }
        print("Blank thumbnails: \(blankCount)/\(captured.count)")
        print("Rejected (tilted): \(rejected.count)")
        print("=== SelfTest Done ===")
        fflush(stdout)
    }

    private static func isBlankImage(_ image: CGImage) -> Bool {
        let size = 8
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: size * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixels,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return true
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let r0 = pixels[0]
        let g0 = pixels[1]
        let b0 = pixels[2]
        let a0 = pixels[3]
        for i in stride(from: 4, to: pixels.count, by: 4) {
            if pixels[i] != r0 || pixels[i + 1] != g0 || pixels[i + 2] != b0 || pixels[i + 3] != a0 {
                return false
            }
        }
        return true
    }

    private static func currentRSSMB() -> Double? {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return nil }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}
