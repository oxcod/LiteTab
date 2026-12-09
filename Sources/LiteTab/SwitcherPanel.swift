import AppKit
import CoreGraphics
import QuartzCore

final class TileView: NSView {
    static let headerHeight: CGFloat = 24
    static let footerHeight: CGFloat = 16
    static let tilePadding: CGFloat = 10
    static let headerGap: CGFloat = 6
    static let footerGap: CGFloat = 4

    var index: Int = 0
    var windowID: CGWindowID = 0
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let appNameLabel = NSTextField(labelWithString: "")
    private let thumbContainer = NSView()
    private let thumbLayer = CALayer()
    private let fallbackIconView = NSImageView()
    private let badgeIconView = NSImageView()
    private let windowTitleLabel = NSTextField(labelWithString: "")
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

        appNameLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        appNameLabel.textColor = .labelColor
        appNameLabel.lineBreakMode = .byTruncatingTail
        appNameLabel.maximumNumberOfLines = 1
        appNameLabel.cell?.truncatesLastVisibleLine = true
        addSubview(appNameLabel)

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 6
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.08).cgColor
        addSubview(thumbContainer)

        thumbLayer.contentsGravity = .resizeAspect
        thumbLayer.masksToBounds = true
        thumbContainer.layer?.addSublayer(thumbLayer)

        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown
        thumbContainer.addSubview(fallbackIconView)

        badgeIconView.imageScaling = .scaleProportionallyUpOrDown
        badgeIconView.wantsLayer = true
        badgeIconView.layer?.shadowColor = NSColor.black.cgColor
        badgeIconView.layer?.shadowOpacity = 0.35
        badgeIconView.layer?.shadowRadius = 3
        badgeIconView.layer?.shadowOffset = CGSize(width: 0, height: -1)
        badgeIconView.isHidden = true
        addSubview(badgeIconView)

        windowTitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        windowTitleLabel.textColor = .secondaryLabelColor
        windowTitleLabel.alignment = .left
        windowTitleLabel.lineBreakMode = .byTruncatingMiddle
        windowTitleLabel.maximumNumberOfLines = 1
        windowTitleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(windowTitleLabel)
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
        let suffix = window.isMinimized ? " · 已最小化" : (window.isHidden ? " · 已隐藏" : "")
        appNameLabel.stringValue = window.appName + suffix
        fallbackIconView.image = window.icon
        badgeIconView.image = window.icon
        windowTitleLabel.stringValue = (window.title == window.appName) ? "" : window.title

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
        let hasThumb = (image != nil)
        fallbackIconView.isHidden = hasThumb
        badgeIconView.isHidden = !hasThumb
    }

    private func updateSelectionAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.borderWidth = 2.5
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0.0
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()

        let pad = Self.tilePadding
        let headerH = Self.headerHeight
        let footerH = Self.footerHeight
        let iconSize: CGFloat = 22
        let contentW = max(0, bounds.width - pad * 2)

        // Header at top
        let headerY = bounds.height - pad - headerH
        iconView.frame = NSRect(
            x: pad,
            y: headerY + (headerH - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )

        let titleX = pad + iconSize + 6
        appNameLabel.frame = NSRect(
            x: titleX,
            y: headerY + (headerH - 17) / 2,
            width: max(0, bounds.width - titleX - pad),
            height: 17
        )

        // Footer at bottom
        windowTitleLabel.frame = NSRect(
            x: pad,
            y: pad,
            width: contentW,
            height: footerH
        )

        // Thumbnail in the middle
        let thumbY = pad + footerH + Self.footerGap
        let thumbTop = headerY - Self.headerGap
        let thumbH = max(0, thumbTop - thumbY)
        thumbContainer.frame = NSRect(
            x: pad,
            y: thumbY,
            width: contentW,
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

        let badgeSize: CGFloat = min(36, min(thumbContainer.bounds.width, thumbContainer.bounds.height) * 0.45)
        badgeIconView.frame = NSRect(
            x: thumbContainer.frame.maxX - badgeSize - 6,
            y: thumbContainer.frame.minY + 6,
            width: badgeSize,
            height: badgeSize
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
    private static let baseTitleHeight: CGFloat = TileView.headerHeight
    private static let baseFooterHeight: CGFloat = TileView.footerHeight
    private static let baseTilePadding: CGFloat = TileView.tilePadding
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

        let chromeH = Self.baseTilePadding * 2 + Self.baseTitleHeight + TileView.headerGap + TileView.footerGap + Self.baseFooterHeight
        let chromeW = Self.baseTilePadding * 2

        let baseTileW = Self.baseThumbSize.width + chromeW
        let baseTileH = Self.baseThumbSize.height + chromeH

        let maxColsAtFull = max(1, Int(floor((maxPanelW - Self.outerPadding * 2 + Self.baseTileSpacing) / (baseTileW + Self.baseTileSpacing))))
        var cols = min(windows.count, maxColsAtFull)
        var rows = Int(ceil(Double(windows.count) / Double(cols)))

        var scaleFactor: CGFloat = 1.0
        let rawH = CGFloat(rows) * baseTileH + CGFloat(max(0, rows - 1)) * Self.baseTileSpacing + Self.outerPadding * 2
        if rawH > maxPanelH {
            let availableForThumbs = maxPanelH - Self.outerPadding * 2 - CGFloat(rows) * chromeH - CGFloat(max(0, rows - 1)) * Self.baseTileSpacing
            let needed = availableForThumbs / (CGFloat(rows) * Self.baseThumbSize.height)
            scaleFactor = max(0.5, min(1.0, needed))

            let scaledTileW = Self.baseThumbSize.width * scaleFactor + chromeW
            let maxColsScaled = max(1, Int(floor((maxPanelW - Self.outerPadding * 2 + Self.baseTileSpacing) / (scaledTileW + Self.baseTileSpacing))))
            cols = min(windows.count, maxColsScaled)
            rows = Int(ceil(Double(windows.count) / Double(cols)))
        }

        let thumbW = (Self.baseThumbSize.width * scaleFactor).rounded()
        let thumbH = (Self.baseThumbSize.height * scaleFactor).rounded()
        let tileW = thumbW + chromeW
        let tileH = thumbH + chromeH
        let spacing = Self.baseTileSpacing

        currentColumns = cols
        currentThumbPointSize = CGSize(width: thumbW, height: thumbH)

        let panelW = CGFloat(cols) * tileW + CGFloat(max(0, cols - 1)) * spacing + Self.outerPadding * 2
        let panelH = CGFloat(rows) * tileH + CGFloat(max(0, rows - 1)) * spacing + Self.outerPadding * 2

        let originX = (visibleFrame.midX - panelW / 2).rounded()
        let originY = (visibleFrame.midY - panelH / 2).rounded()
        setFrame(NSRect(x: originX, y: originY, width: panelW, height: panelH), display: false)
        effectView.frame = NSRect(x: 0, y: 0, width: panelW, height: panelH)

        for (i, win) in windows.enumerated() {
            let row = i / cols
            let col = i % cols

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
