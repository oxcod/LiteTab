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

    func cachedImage(for id: CGWindowID) -> CGImage? {
        cache[id]
    }

    func prune(keeping validIDs: Set<CGWindowID>) {
        cache = cache.filter { validIDs.contains($0.key) }
        lruOrder.removeAll { !validIDs.contains($0) }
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

    func refresh(
        windows: [WindowInfo],
        maxPointSize: CGSize,
        scale: CGFloat,
        onImage: @escaping @MainActor (CGWindowID, CGImage) -> Void,
        onFinished: (@MainActor () -> Void)? = nil
    ) {
        currentTask?.cancel()

        let allIDs = Set(windows.map { $0.id })
        prune(keeping: allIDs)

        let capturableIDs = windows
            .filter { !$0.isMinimized && !$0.isHidden }
            .map { $0.id }

        guard !capturableIDs.isEmpty else {
            onFinished?()
            return
        }

        let maxPixelWidth = max(1, Int((maxPointSize.width * scale).rounded()))
        let maxPixelHeight = max(1, Int((maxPointSize.height * scale).rounded()))
        let concurrencyLimit = maxConcurrency

        currentTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    onFinished?()
                }
            }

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

            let targets: [(CGWindowID, SCWindow)] = capturableIDs.compactMap { wid in
                guard let scWin = scMap[wid] else { return nil }
                return (wid, scWin)
            }

            await withTaskGroup(of: (CGWindowID, CGImage)?.self) { group in
                var iterator = targets.makeIterator()
                var inFlight = 0

                func enqueueNext() {
                    guard !Task.isCancelled, let (wid, scWin) = iterator.next() else { return }
                    inFlight += 1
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
                            return (wid, img)
                        } catch {
                            return nil
                        }
                    }
                }

                for _ in 0..<min(concurrencyLimit, targets.count) {
                    enqueueNext()
                }

                for await item in group {
                    inFlight -= 1
                    if Task.isCancelled { break }
                    if let (wid, img) = item {
                        self?.store(img, for: wid)
                        onImage(wid, img)
                    }
                    enqueueNext()
                }
            }
        }
    }
}
