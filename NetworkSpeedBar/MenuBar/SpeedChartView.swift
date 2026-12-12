import AppKit

/// Line chart of the last hour of total download/upload speed, shown inside
/// the menu. It only draws while the menu is open (AppKit never draws a view
/// that is not on screen), and only when a new 10-second point arrives.
final class SpeedChartView: NSView {
    /// Same width as the menu: the 264 pt process rows plus the menu's own
    /// text margins (about 20 pt left, 14 pt right, measured with NSMenu.size).
    static let size = NSSize(width: 298, height: 120)

    private var rx: [Float] = []
    private var tx: [Float] = []

    private let insets = NSEdgeInsets(top: 22, left: 20, bottom: 18, right: 14)
    private let labelFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize { Self.size }

    func update(rx: [Float], tx: [Float]) {
        self.rx = rx
        self.tx = tx
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let plot = NSRect(
            x: bounds.minX + insets.left,
            y: bounds.minY + insets.bottom,
            width: bounds.width - insets.left - insets.right,
            height: bounds.height - insets.top - insets.bottom
        )

        let peak = max(rx.max() ?? 0, tx.max() ?? 0)
        let scale = Self.niceCeiling(Double(peak))

        drawText("过去 1 小时", at: NSPoint(x: plot.minX, y: plot.maxY + 4), color: .secondaryLabelColor)
        drawLegend(rightEdge: plot.maxX, y: plot.maxY + 4)

        // Frame and a middle grid line.
        NSColor.separatorColor.setStroke()
        let frame = NSBezierPath(rect: plot.insetBy(dx: 0.5, dy: 0.5))
        frame.lineWidth = 0.5
        frame.stroke()
        let grid = NSBezierPath()
        grid.move(to: NSPoint(x: plot.minX, y: plot.midY))
        grid.line(to: NSPoint(x: plot.maxX, y: plot.midY))
        grid.lineWidth = 0.5
        grid.setLineDash([2, 2], count: 2, phase: 0)
        grid.stroke()

        drawText("60 分钟前", at: NSPoint(x: plot.minX, y: bounds.minY + 3), color: .tertiaryLabelColor)
        let now = "现在"
        drawText(now, at: NSPoint(x: plot.maxX - textWidth(now), y: bounds.minY + 3), color: .tertiaryLabelColor)

        guard rx.count >= 2 else {
            let waiting = "收集中，每 10 秒一个点"
            drawText(waiting, at: NSPoint(x: plot.midX - textWidth(waiting) / 2, y: plot.midY - 6), color: .secondaryLabelColor)
            return
        }

        let peakLabel = SpeedFormatter.formatSpeed(UInt64(scale))
        drawText(peakLabel, at: NSPoint(x: plot.minX + 3, y: plot.maxY - 14), color: .tertiaryLabelColor)

        drawLine(tx, in: plot, scale: scale, color: .systemOrange)
        drawLine(rx, in: plot, scale: scale, color: .systemBlue)
    }

    /// Newest point at the right edge; one hour spans the full width.
    private func drawLine(_ values: [Float], in plot: NSRect, scale: Double, color: NSColor) {
        guard values.count >= 2, scale > 0 else { return }
        let step = plot.width / CGFloat(SpeedHistory.capacity - 1)
        let path = NSBezierPath()
        for (index, value) in values.enumerated() {
            let fromRight = CGFloat(values.count - 1 - index)
            let x = plot.maxX - fromRight * step
            let ratio = min(Double(value) / scale, 1)
            let y = plot.minY + CGFloat(ratio) * plot.height
            if index == 0 {
                path.move(to: NSPoint(x: x, y: y))
            } else {
                path.line(to: NSPoint(x: x, y: y))
            }
        }
        color.setStroke()
        path.lineWidth = 1.2
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func drawLegend(rightEdge: CGFloat, y: CGFloat) {
        let items: [(String, NSColor)] = [("↓ 下载", .systemBlue), ("↑ 上传", .systemOrange)]
        var x = rightEdge
        for (title, color) in items.reversed() {
            x -= textWidth(title)
            drawText(title, at: NSPoint(x: x, y: y), color: color)
            x -= 10
        }
    }

    private func drawText(_ text: String, at point: NSPoint, color: NSColor) {
        (text as NSString).draw(at: point, withAttributes: [.font: labelFont, .foregroundColor: color])
    }

    private func textWidth(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: labelFont]).width
    }

    /// Rounds the peak up to 1, 2 or 5 x 10^n KB/s, MB/s or GB/s, so the
    /// scale label is a round number. Never below 1 KB/s, so idle noise
    /// stays flat.
    static func niceCeiling(_ value: Double) -> Double {
        let kilo = 1_024.0
        guard value > kilo else { return kilo }
        let unit: Double
        if value < kilo * kilo {
            unit = kilo
        } else if value < kilo * kilo * kilo {
            unit = kilo * kilo
        } else {
            unit = kilo * kilo * kilo
        }
        let scaled = value / unit
        for nice in [1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1_000.0] where scaled <= nice {
            return nice * unit
        }
        return scaled.rounded(.up) * unit
    }
}
