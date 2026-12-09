import CoreGraphics
import Foundation
import ScreenCaptureKit

@MainActor
final class ThumbnailService {
    private var cache: [CGWindowID: CGImage] = [:]
    private var lruOrder: [CGWindowID] = []
    private let maxCacheCount = 40
    private let maxConcurrency = 8
    private var currentTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?

    func cachedImage(for id: CGWindowID) -> CGImage? {
        cache[id]
    }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    private func store(_ image: CGImage, for id: CGWindowID) {
        cache[id] = image
        if let idx = lruOrder.firstIndex(of: id) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(id)
        while lruOrder.count > maxCacheCount {
            let oldest = lruOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    nonisolated static func isFlat(_ image: CGImage) -> Bool {
        let size = 32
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
            return false
        }
        ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let samplePoints: [(Int, Int)] = [
            (4, 4), (27, 4), (4, 27), (27, 27),
            (16, 2), (16, 29), (2, 16), (29, 16)
        ]
        for (x, y) in samplePoints {
            let alpha = pixels[(y * size + x) * 4 + 3]
            if alpha <= 8 {
                return false
            }
        }
        return true
    }

    func refresh(
        windows: [WindowInfo],
        maxPointSize: CGSize,
        scale: CGFloat,
        onImage: @escaping @MainActor (CGWindowID, CGImage) -> Void,
        onRejected: (@MainActor (CGWindowID) -> Void)? = nil,
        onFinished: (@MainActor () -> Void)? = nil
    ) {
        currentTask?.cancel()

        let capturableIDs = windows
            .filter { !$0.isMinimized && !$0.isHidden && $0.isOnScreen }
            .map { $0.id }

        guard !capturableIDs.isEmpty else {
            onFinished?()
            return
        }

        let maxPixelWidth = max(1, Int((maxPointSize.width * scale).rounded()))
        let maxPixelHeight = max(1, Int((maxPointSize.height * scale).rounded()))

        currentTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    onFinished?()
                }
            }
            guard let self = self else { return }
            await self.capture(
                ids: capturableIDs,
                maxPixel: (maxPixelWidth, maxPixelHeight),
                onImage: onImage,
                onRejected: onRejected
            )
        }
    }

    func warmCache(windows: [WindowInfo], maxPointSize: CGSize, scale: CGFloat) {
        warmTask?.cancel()

        let capturableIDs = windows
            .filter { !$0.isMinimized && !$0.isHidden && $0.isOnScreen }
            .map { $0.id }

        guard !capturableIDs.isEmpty else { return }

        let maxPixelWidth = max(1, Int((maxPointSize.width * scale).rounded()))
        let maxPixelHeight = max(1, Int((maxPointSize.height * scale).rounded()))

        warmTask = Task { [weak self] in
            guard let self = self else { return }
            await self.capture(
                ids: capturableIDs,
                maxPixel: (maxPixelWidth, maxPixelHeight),
                onImage: nil,
                onRejected: nil
            )
        }
    }

    private func capture(
        ids: [CGWindowID],
        maxPixel: (Int, Int),
        onImage: (@MainActor (CGWindowID, CGImage) -> Void)?,
        onRejected: (@MainActor (CGWindowID) -> Void)?
    ) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            true,
            onScreenWindowsOnly: false
        ) else {
            return
        }

        if Task.isCancelled { return }

        var scMap: [CGWindowID: SCWindow] = [:]
        scMap.reserveCapacity(content.windows.count)
        for scWin in content.windows {
            scMap[scWin.windowID] = scWin
        }

        let targets: [(CGWindowID, SCWindow)] = ids.compactMap { wid in
            guard let scWin = scMap[wid] else { return nil }
            return (wid, scWin)
        }

        let concurrencyLimit = maxConcurrency
        let (maxPixelWidth, maxPixelHeight) = maxPixel

        await withTaskGroup(of: (CGWindowID, CGImage, Bool)?.self) { group in
            var iterator = targets.makeIterator()

            func enqueueNext() {
                guard !Task.isCancelled, let (wid, scWin) = iterator.next() else { return }
                group.addTask {
                    if Task.isCancelled { return nil }
                    let config = SCStreamConfiguration()
                    let srcW = max(1.0, scWin.frame.width)
                    let srcH = max(1.0, scWin.frame.height)
                    let ratio = min(Double(maxPixelWidth) / srcW, Double(maxPixelHeight) / srcH)
                    config.width = max(1, Int((srcW * ratio).rounded()))
                    config.height = max(1, Int((srcH * ratio).rounded()))
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    config.scalesToFit = true

                    let filter = SCContentFilter(desktopIndependentWindow: scWin)
                    do {
                        let img = try await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        )
                        let flat = ThumbnailService.isFlat(img)
                        return (wid, img, flat)
                    } catch {
                        return nil
                    }
                }
            }

            for _ in 0..<min(concurrencyLimit, targets.count) {
                enqueueNext()
            }

            for await item in group {
                if Task.isCancelled { break }
                if let (wid, img, flat) = item {
                    if flat {
                        self.store(img, for: wid)
                        onImage?(wid, img)
                    } else {
                        onRejected?(wid)
                    }
                }
                enqueueNext()
            }
        }
    }
}
