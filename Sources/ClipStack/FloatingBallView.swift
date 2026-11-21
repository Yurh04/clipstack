import AppKit

/// Geometry for the draggable floating ball.
enum FloatingBallMetrics {
    static let diameter: CGFloat = 50
    /// Transparent room around the ball for its drop shadow and hover scale.
    /// A window clips its content, so the blur has to fade out completely
    /// inside this margin; otherwise the cut-off shadow shows up as a faint
    /// square around the ball.
    static let margin: CGFloat = 24
    /// Colored glow that sits under the ball. Its radius grows on hover.
    static let shadowRadius: CGFloat = 9
    static let hoveredShadowRadius: CGFloat = 12
    static let size = CGSize(width: diameter + margin * 2, height: diameter + margin * 2)
    static var ballRect: NSRect {
        NSRect(x: margin, y: margin, width: diameter, height: diameter)
    }
    /// Extra slack around the ball that still counts as a hit.
    static let hitSlop: CGFloat = 6
    static var hitRect: NSRect {
        ballRect.insetBy(dx: -hitSlop, dy: -hitSlop)
    }
}

/// A circular, always-on-top ball drawn with Core Animation for smooth hover and
/// drag feedback. Mouse handling lives in AppKit so moving the window follows
/// the cursor without resizing/coordinate feedback loops.
final class FloatingBallView: NSView {
    var onTap: (() -> Void)?
    /// Called once when the pointer has moved far enough to become a drag.
    var onDragBegan: (() -> Void)?
    /// Called after every drag move, once the ball window has its new origin.
    var onDragMoved: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    private var hovered = false
    private var pressed = false
    private var mouseDownLocation: NSPoint?
    private var windowStartOrigin: NSPoint?
    private var isDragging = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        configureLayer()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static let glowColor = NSColor(
        calibratedRed: 0.34, green: 0.42, blue: 0.98, alpha: 1
    )

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func rgb(
        _ red: CGFloat,
        _ green: CGFloat,
        _ blue: CGFloat,
        alpha: CGFloat = 1
    ) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private func configureLayer() {
        guard let layer else { return }
        layer.masksToBounds = false
        layer.shadowColor = Self.glowColor.cgColor
        layer.shadowOpacity = 0.42
        layer.shadowRadius = FloatingBallMetrics.shadowRadius
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowPath = CGPath(ellipseIn: FloatingBallMetrics.ballRect, transform: nil)
        layer.contentsScale = window?.backingScaleFactor ?? 2
        layer.needsDisplayOnBoundsChange = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layer?.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = FloatingBallMetrics.ballRect
        let highlight = hovered ? 1.12 : 1.0
        let center = CGPoint(
            x: rect.midX - rect.width * 0.12,
            y: rect.midY + rect.height * 0.13
        )

        // Base sphere: a radial gradient clipped to the circle. Core Graphics
        // is used instead of NSGradient because NSGradient fades toward the
        // corners of the rect, which leaves the rim flat instead of shaded.
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.addEllipse(in: rect)
            context.clip()
            let base = CGGradient(
                colorsSpace: Self.colorSpace,
                colors: [
                    Self.rgb(0.42, 0.50, 1.00),
                    Self.rgb(0.23, 0.29, 0.90),
                    Self.rgb(0.07, 0.08, 0.38)
                ] as CFArray,
                locations: [0.0, 0.48, 1.0]
            )
            if let base {
                context.drawRadialGradient(
                    base,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: rect.width * 0.62,
                    options: [.drawsAfterEndLocation]
                )
            }

            // Crisp specular glint, a soft ellipse near the upper-left.
            let glintRect = NSRect(
                x: rect.minX + rect.width * 0.15,
                y: rect.minY + rect.height * 0.63,
                width: rect.width * 0.29,
                height: rect.height * 0.16
            )
            context.saveGState()
            context.addEllipse(in: glintRect)
            context.clip()
            let glint = CGGradient(
                colorsSpace: Self.colorSpace,
                colors: [
                    Self.rgb(1, 1, 1, alpha: 0.50 * highlight),
                    Self.rgb(1, 1, 1, alpha: 0)
                ] as CFArray,
                locations: [0.0, 1.0]
            )
            if let glint {
                context.drawRadialGradient(
                    glint,
                    startCenter: CGPoint(x: glintRect.midX, y: glintRect.midY),
                    startRadius: 0,
                    endCenter: CGPoint(x: glintRect.midX, y: glintRect.midY),
                    endRadius: glintRect.width * 0.5,
                    options: []
                )
            }
            context.restoreGState()
            context.restoreGState()
        }

        // Thin rim so the edge stays readable on light and dark backdrops.
        NSColor.white.withAlphaComponent(hovered ? 0.28 : 0.18).setStroke()
        let rim = NSBezierPath(ovalIn: rect.insetBy(dx: 0.6, dy: 0.6))
        rim.lineWidth = 1
        rim.stroke()

        // Brighter arc across the top edge sells the glass curvature.
        let topArc = NSBezierPath()
        topArc.appendArc(
            withCenter: NSPoint(x: rect.midX, y: rect.midY),
            radius: rect.width / 2 - 1.2,
            startAngle: 30,
            endAngle: 150
        )
        topArc.lineWidth = 1
        NSColor.white.withAlphaComponent(0.30 * highlight).setStroke()
        topArc.stroke()

        if let icon = iconImage() {
            let iconSize = icon.size
            let iconRect = NSRect(
                x: rect.midX - iconSize.width / 2,
                y: rect.midY - iconSize.height / 2,
                width: iconSize.width,
                height: iconSize.height
            )
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 1.5
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            icon.draw(in: iconRect)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func iconImage() -> NSImage? {
        let sizeConfig = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let colorConfig = NSImage.SymbolConfiguration(paletteColors: [.white])
        guard let base = NSImage(
            systemSymbolName: "clipboard.fill",
            accessibilityDescription: "ClipStack"
        )?.withSymbolConfiguration(sizeConfig) else { return nil }
        return base.withSymbolConfiguration(colorConfig) ?? base
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: FloatingBallMetrics.ballRect.insetBy(dx: -8, dy: -8),
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    /// The window is larger than the ball so the drop shadow has room to fade
    /// out. Clicks in that transparent margin should not toggle the panel, so
    /// only the ball itself is interactive.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard FloatingBallMetrics.hitRect.contains(point) else { return nil }
        return super.hitTest(point)
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    private func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        needsDisplay = true
        updateTransform(duration: 0.18, animatedShadow: true)
    }

    private func setPressed(_ value: Bool) {
        guard value != pressed else { return }
        pressed = value
        updateTransform(duration: 0.12, animatedShadow: false)
    }

    private func updateTransform(duration: TimeInterval, animatedShadow: Bool) {
        let scale: CGFloat = pressed ? 0.94 : (hovered ? 1.06 : 1.0)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            layer?.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            guard animatedShadow else { return }
            layer?.shadowOpacity = hovered ? 0.55 : 0.42
            layer?.shadowRadius = hovered
                ? FloatingBallMetrics.hoveredShadowRadius
                : FloatingBallMetrics.shadowRadius
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = NSEvent.mouseLocation
        windowStartOrigin = window?.frame.origin
        isDragging = false
        setPressed(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownLocation, let start = windowStartOrigin else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - down.x
        let dy = now.y - down.y
        if !isDragging {
            guard hypot(dx, dy) >= 3 else { return }
            isDragging = true
            onDragBegan?()
        }
        window?.setFrameOrigin(NSPoint(x: start.x + dx, y: start.y + dy))
        onDragMoved?()
    }

    override func mouseUp(with event: NSEvent) {
        let wasDragging = isDragging
        mouseDownLocation = nil
        windowStartOrigin = nil
        isDragging = false
        setPressed(false)
        if wasDragging {
            onDragEnded?()
        } else {
            onTap?()
        }
    }
}

/// Non-activating panel so clicking or dragging the ball never steals focus
/// from the app the user is working in.
final class FloatingBallPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
