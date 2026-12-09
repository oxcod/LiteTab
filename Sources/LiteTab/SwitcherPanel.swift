import AppKit
import CoreGraphics
import QuartzCore

final class TileView: NSView {
    var index: Int = 0
    var windowID: CGWindowID = 0
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let thumbContainer = NSView()
    private let thumbLayer = CALayer()
    private let fallbackIconView = NSImageView()
    private var trackingArea: NSTrackingArea?

    var isSelected: Bool = false {
        didSet { updateSelectionAppearance() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(titleLabel)

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 6
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        addSubview(thumbContainer)

        thumbLayer.contentsGravity = .resizeAspect
        thumbLayer.masksToBounds = true
        thumbContainer.layer?.addSublayer(thumbLayer)

        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown
        thumbContainer.addSubview(fallbackIconView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        index: Int,
        window: WindowInfo,
        thumbnail: CGImage?,
        selected: Bool,
        scale: CGFloat
    ) {
        self.index = index
        self.windowID = window.id

        iconView.image = window.icon
        let prefix = window.isMinimized ? "[最小化] " : (window.isHidden ? "[隐藏] " : "")
        titleLabel.stringValue = prefix + window.title
        fallbackIconView.image = window.icon

        alphaValue = (window.isMinimized || window.isHidden) ? 0.65 : 1.0

        setThumbnail(thumbnail, backingScale: scale)
        isSelected = selected
        needsLayout = true
    }

    func setThumbnail(_ image: CGImage?, backingScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.contentsScale = backingScale
        thumbLayer.contents = image
        CATransaction.commit()
        fallbackIconView.isHidden = (image != nil)
    }

    private func updateSelectionAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelected {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.borderWidth = 2.0
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0.0
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()

        let pad: CGFloat = max(6, min(10, bounds.width * 0.04))
        let headerH: CGFloat = max(16, min(22, bounds.height * 0.14))
        let iconSize: CGFloat = min(16, headerH - 2)
        let topY = bounds.height - pad - headerH

        iconView.frame = NSRect(
            x: pad,
            y: topY + (headerH - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )

        let titleX = pad + iconSize + 6
        titleLabel.frame = NSRect(
            x: titleX,
            y: topY + (headerH - 16) / 2,
            width: max(0, bounds.width - titleX - pad),
            height: 16
        )

        let thumbH = max(0, topY - pad - 6)
        thumbContainer.frame = NSRect(
            x: pad,
            y: pad,
            width: max(0, bounds.width - pad * 2),
            height: thumbH
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = thumbContainer.bounds
        CATransaction.commit()

        let fallbackSize = min(64, min(thumbContainer.bounds.width, thumbContainer.bounds.height) * 0.65)
        fallbackIconView.frame = NSRect(
            x: (thumbContainer.bounds.width - fallbackSize) / 2,
            y: (thumbContainer.bounds.height - fallbackSize) / 2,
            width: fallbackSize,
            height: fallbackSize
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(index)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(index)
    }
}

final class SwitcherPanel: NSPanel {
    private static let baseThumbSize = CGSize(width: 230, height: 145)
    private static let baseTitleHeight: CGFloat = 22
    private static let baseTilePadding: CGFloat = 10
    private static let baseTileSpacing: CGFloat = 8
    private static let outerPadding: CGFloat = 16

    private let effectView = NSVisualEffectView()
    private var tilePool: [TileView] = []
    private var activeTiles: [TileView] = []
    private var tileByWindowID: [CGWindowID: TileView] = [:]

    private(set) var currentColumns: Int = 1
    private(set) var currentThumbPointSize: CGSize = SwitcherPanel.baseThumbSize
    private(set) var currentBackingScale: CGFloat = 2.0

    var onHoverIndex: ((Int) -> Void)?
    var onClickIndex: ((Int) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]
        contentView = effectView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func targetScreen() -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        for screen in NSScreen.screens where screen.frame.contains(mouseLoc) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func dequeueTile(at idx: Int) -> TileView {
        if idx < tilePool.count {
            return tilePool[idx]
        }
        let tile = TileView(frame: .zero)
        tile.onHover = { [weak self] hovered in
            self?.onHoverIndex?(hovered)
        }
        tile.onClick = { [weak self] clicked in
            self?.onClickIndex?(clicked)
        }
        tilePool.append(tile)
        return tile
    }

    func configure(
        windows: [WindowInfo],
        selectedIndex: Int,
        cachedImage: (CGWindowID) -> CGImage?
    ) {
        for tile in activeTiles {
            tile.removeFromSuperview()
        }
        activeTiles.removeAll(keepingCapacity: true)
        tileByWindowID.removeAll(keepingCapacity: true)

        guard !windows.isEmpty else { return }

        let screen = targetScreen()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        currentBackingScale = screen?.backingScaleFactor ?? 2.0

        let maxPanelW = visibleFrame.width * 0.90
        let maxPanelH = visibleFrame.height * 0.80

        let baseTileW = Self.baseThumbSize.width + Self.baseTilePadding * 2
        let baseTileH = Self.baseThumbSize.height + Self.baseTitleHeight + Self.baseTilePadding * 2 + 6

        let maxColsAtFull = max(1, Int(floor((maxPanelW - Self.outerPadding * 2 + Self.baseTileSpacing) / (baseTileW + Self.baseTileSpacing))))
        var cols = min(windows.count, maxColsAtFull)
        var rows = Int(ceil(Double(windows.count) / Double(cols)))

        var scaleFactor: CGFloat = 1.0
        let rawH = CGFloat(rows) * baseTileH + CGFloat(max(0, rows - 1)) * Self.baseTileSpacing + Self.outerPadding * 2
        if rawH > maxPanelH {
            let needed = (maxPanelH - Self.outerPadding * 2) / (rawH - Self.outerPadding * 2)
            scaleFactor = max(0.5, needed)

            let scaledTileW = baseTileW * scaleFactor
            let scaledSpacing = Self.baseTileSpacing * scaleFactor
            let maxColsScaled = max(1, Int(floor((maxPanelW - Self.outerPadding * 2 + scaledSpacing) / (scaledTileW + scaledSpacing))))
            cols = min(windows.count, maxColsScaled)
            rows = Int(ceil(Double(windows.count) / Double(cols)))
        }

        let tileW = (baseTileW * scaleFactor).rounded()
        let tileH = (baseTileH * scaleFactor).rounded()
        let spacing = (Self.baseTileSpacing * scaleFactor).rounded()

        currentColumns = cols
        currentThumbPointSize = CGSize(
            width: Self.baseThumbSize.width * scaleFactor,
            height: Self.baseThumbSize.height * scaleFactor
        )

        let panelW = CGFloat(cols) * tileW + CGFloat(max(0, cols - 1)) * spacing + Self.outerPadding * 2
        let panelH = CGFloat(rows) * tileH + CGFloat(max(0, rows - 1)) * spacing + Self.outerPadding * 2

        let originX = (visibleFrame.midX - panelW / 2).rounded()
        let originY = (visibleFrame.midY - panelH / 2).rounded()
        setFrame(NSRect(x: originX, y: originY, width: panelW, height: panelH), display: false)
        effectView.frame = NSRect(x: 0, y: 0, width: panelW, height: panelH)

        for (i, win) in windows.enumerated() {
            let row = i / cols
            let col = i % cols

            // Center the last row if it has fewer items than cols
            let itemsInRow = (row == rows - 1) ? (windows.count - row * cols) : cols
            let rowWidth = CGFloat(itemsInRow) * tileW + CGFloat(max(0, itemsInRow - 1)) * spacing
            let rowStartX = ((panelW - rowWidth) / 2).rounded()

            let x = rowStartX + CGFloat(col) * (tileW + spacing)
            let y = panelH - Self.outerPadding - CGFloat(row + 1) * tileH - CGFloat(row) * spacing

            let tile = dequeueTile(at: i)
            tile.frame = NSRect(x: x, y: y, width: tileW, height: tileH)
            tile.configure(
                index: i,
                window: win,
                thumbnail: cachedImage(win.id),
                selected: (i == selectedIndex),
                scale: currentBackingScale
            )
            effectView.addSubview(tile)
            activeTiles.append(tile)
            tileByWindowID[win.id] = tile
        }
    }

    func updateSelection(index: Int) {
        for (i, tile) in activeTiles.enumerated() {
            let shouldSelect = (i == index)
            if tile.isSelected != shouldSelect {
                tile.isSelected = shouldSelect
            }
        }
    }

    func updateThumbnail(windowID: CGWindowID, image: CGImage) {
        tileByWindowID[windowID]?.setThumbnail(image, backingScale: currentBackingScale)
    }
}
