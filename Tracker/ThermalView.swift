import AppKit

/// The Thermal tab, laid out like Visualizations: one rounded chart card with
/// temperatures on the left axis and fan speeds on the right, then a strip of
/// legend panes. Graphs only — the Energy tab already ranks the processes
/// doing the heating.
final class ThermalView: NSView {
    /// Fixed temperature scale, °C. Apple Silicon throttles a little above
    /// 100, so the top of the band is where trouble shows.
    static let tempRange: ClosedRange<Double> = 20...110

    private let groups: [ThermalGroup]
    private let fanCount: Int
    private let chart = ThermalChartView()
    private var tempChips: [LegendChip] = []
    private var fanChips: [LegendChip] = []
    private var leftLabels: [NSTextField] = []
    private var rightLabels: [NSTextField] = []

    init(groups: [ThermalGroup], fanCount: Int, available: Bool) {
        self.groups = groups
        self.fanCount = fanCount
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        guard available else {
            let note = NSTextField(labelWithString: "Sensors unavailable")
            note.font = .systemFont(ofSize: 13)
            note.textColor = .secondaryLabelColor
            note.translatesAutoresizingMaskIntoConstraints = false
            addSubview(note)
            NSLayoutConstraint.activate([
                note.centerXAnchor.constraint(equalTo: centerXAnchor),
                note.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            return
        }
        buildLayout()
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func update(history: ThermalHistory) {
        guard !leftLabels.isEmpty else { return }   // "Sensors unavailable"
        let unit = TemperatureUnit.load()
        let r = Self.tempRange
        for (label, c) in zip(leftLabels, [r.upperBound, (r.lowerBound + r.upperBound) / 2,
                                           r.lowerBound]) {
            label.stringValue = unit.axis(c)
        }

        let frames = history.frames
        let fanScale = frames.flatMap(\.fans).map(\.maxRPM).max() ?? 0
        if fanCount > 0, fanScale > 0 {
            for (label, v) in zip(rightLabels, [fanScale, fanScale / 2, 0]) {
                label.stringValue = v == 0 ? "0" : "\(Self.rpm(v)) RPM"
            }
        }

        // Hovering pauses the chart (like Visualizations); the legend stays
        // live. Sync first: it releases a hover the pointer has already left.
        chart.syncHoverFromCursor()
        if !chart.isFrozen {
            chart.setLines(lines(frames: frames, unit: unit, fanScale: fanScale),
                           times: frames.map(\.time), capacity: history.capacity)
        }

        guard let last = frames.last else { return }
        for (g, chip) in zip(groups, tempChips) {
            chip.setValue(last.temps[g].map(unit.format) ?? "—")
        }
        for (i, chip) in fanChips.enumerated() where i < last.fans.count {
            let rpm = last.fans[i].rpm
            // Apple Silicon fans stop outright at light load; that's normal.
            chip.setValue(rpm < 1 ? "Off" : "\(Self.rpm(rpm)) RPM")
        }
    }

    // MARK: private

    private var tempColors: [NSColor] = []
    private var fanColors: [NSColor] = []

    /// Fans first so the temperatures draw on top of them.
    private func lines(frames: [ThermalFrame], unit: TemperatureUnit,
                       fanScale: Double) -> [ThermalLine] {
        let r = Self.tempRange
        let span = r.upperBound - r.lowerBound
        var out: [ThermalLine] = []
        if fanScale > 0 {
            for i in 0..<fanCount {
                let raw = frames.map { i < $0.fans.count ? $0.fans[i].rpm : .nan }
                out.append(ThermalLine(
                    name: "Fan \(i + 1)", color: fanColors[i % max(1, fanColors.count)],
                    width: 1.5, norm: raw.map { $0 / fanScale }, raw: raw,
                    format: { $0 < 1 ? "Off" : "\(Self.rpm($0)) RPM" }))
            }
        }
        for (gi, g) in groups.enumerated() where gi < tempColors.count {
            let raw = frames.map { $0.temps[g] ?? .nan }
            out.append(ThermalLine(
                name: g.rawValue, color: tempColors[gi], width: 2.5,
                norm: raw.map { ($0 - r.lowerBound) / span }, raw: raw,
                format: unit.format))
        }
        return out
    }

    /// Same geometry as the Visualizations tab: card, axis labels outside its
    /// left and right edges, hairline, centered legend panes.
    private func buildLayout() {
        chart.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chart)
        leftLabels = (0..<3).map { _ in ChartWindowController.axisLabel("", alignment: .right) }
        rightLabels = (0..<3).map { _ in ChartWindowController.axisLabel("", alignment: .left) }
        (leftLabels + rightLabels).forEach(addSubview)

        tempChips = groups.map { LegendChip(name: $0.rawValue, color: .gray) }
        var columns = [ChartWindowController.legendColumn(title: "Temperature", chips: tempChips)]
        if fanCount > 0 {
            fanChips = (0..<fanCount).map { LegendChip(name: "Fan \($0 + 1)", color: .gray) }
            columns.append(ChartWindowController.legendColumn(title: "Fans", chips: fanChips))
        } else {
            let none = LegendChip(name: "No fans", color: .clear)
            columns.append(ChartWindowController.legendColumn(title: "Fans", chips: [none]))
        }
        let strip = NSStackView(views: columns)
        strip.orientation = .horizontal
        strip.alignment = .top
        strip.spacing = 12
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        let axisW: CGFloat = 56
        let pad: CGFloat = 16
        var cs: [NSLayoutConstraint] = [
            chart.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad + axisW + 6),
            chart.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(pad + axisW + 6)),
            chart.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            chart.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -pad),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            divider.heightAnchor.constraint(equalToConstant: 1),

            strip.centerXAnchor.constraint(equalTo: centerXAnchor),
            strip.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: pad),
            strip.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -pad),
            strip.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: pad),
            strip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
        ]
        for (labels, leftSide) in [(leftLabels, true), (rightLabels, false)] {
            cs += [
                labels[0].topAnchor.constraint(equalTo: chart.topAnchor),
                labels[1].centerYAnchor.constraint(equalTo: chart.centerYAnchor),
                labels[2].bottomAnchor.constraint(equalTo: chart.bottomAnchor),
            ]
            for l in labels {
                cs.append(l.widthAnchor.constraint(equalToConstant: axisW))
                cs.append(leftSide
                    ? l.trailingAnchor.constraint(equalTo: chart.leadingAnchor, constant: -6)
                    : l.leadingAnchor.constraint(equalTo: chart.trailingAnchor, constant: 6))
            }
        }
        NSLayoutConstraint.activate(cs)
    }

    /// Re-read the palette (Preferences changed it) and recolour.
    func applyColors() {
        let c = ChartColors.load()
        let light = effectiveAppearance.isLight
        let tempColors = groups.map { g -> NSColor in
            switch g {
            case .cpu:     return c.pSys
            case .gpu:     return c.gpu
            case .ssd:     return c.diskRead
            case .battery: return c.battery
            case .air:     return c.memory
            }
        }.map { $0.onSurface(light: light) }
        let fanColors = [c.eUser, c.netRx].map { $0.onSurface(light: light) }
        // The chart picks these up with the next sample.
        self.tempColors = tempColors
        self.fanColors = fanColors
        zip(tempChips, tempColors).forEach { $0.setColor($1) }
        for (i, chip) in fanChips.enumerated() { chip.setColor(fanColors[i % fanColors.count]) }
    }

    private static let rpmFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    private static func rpm(_ v: Double) -> String {
        rpmFormatter.string(from: NSNumber(value: v)) ?? "\(Int(v))"
    }
}

/// One drawn series: `norm` is 0…1 of the card's height, `raw` the value
/// the tooltip reports; NaN in either is a gap.
private struct ThermalLine {
    let name: String
    let color: NSColor
    let width: CGFloat
    let norm: [Double]
    let raw: [Double]
    let format: (Double) -> String
}

/// The card itself: system text background, rounded border, smoothed lines.
/// Hovering works like Visualizations: the chart holds still, the nearest
/// line lights up while the rest recede, and a tooltip gives its reading.
private final class ThermalChartView: NSView {
    private var lines: [ThermalLine] = []
    private var times: [Date] = []
    /// History slots across the card's width, so the span matches the
    /// Visualizations chart for the same duration setting.
    private var capacity = 300

    private let tooltip = ChartTooltipView()
    private let pausedLabel: NSTextField = {
        let t = NSTextField(labelWithString: "Paused")
        t.font = .systemFont(ofSize: 9, weight: .semibold)
        t.textColor = .secondaryLabelColor
        t.isHidden = true
        return t
    }()
    private var lastMouse: NSPoint?
    private var highlighted: Int?
    private(set) var isFrozen = false

    /// How close (pt) the pointer must be to a line to pick it.
    private static let hitTolerance: CGFloat = 12

    override var isOpaque: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        applyBorderColor()
        addSubview(pausedLabel)
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    func setLines(_ lines: [ThermalLine], times: [Date], capacity: Int) {
        self.lines = lines
        self.times = times
        self.capacity = max(1, capacity)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBorderColor()
        needsDisplay = true
    }

    private func applyBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        pausedLabel.sizeToFit()
        pausedLabel.setFrameOrigin(NSPoint(x: bounds.minX + 8,
                                           y: bounds.maxY - pausedLabel.frame.height - 6))
    }

    // MARK: drawing

    /// Inset so a line at 0 or 1 isn't half-clipped by the card's edge.
    private var plot: NSRect { bounds.insetBy(dx: 0, dy: 3) }
    private var colW: CGFloat { plot.width / CGFloat(capacity) }
    /// x of sample i: right-aligned, the newest at the right edge.
    private func x(_ i: Int) -> CGFloat {
        plot.maxX - CGFloat(times.count - i) * colW + colW / 2
    }
    private func y(_ v: Double) -> CGFloat {
        plot.minY + CGFloat(min(1, max(0, v))) * plot.height
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let light = effectiveAppearance.isLight
        for (li, line) in lines.enumerated() {
            let color = highlighted.map { $0 == li } ?? true
                ? line.color : HistoryRenderer.ghost(line.color, light: light)
            stroke(line, color: color)
        }
    }

    private func stroke(_ line: ThermalLine, color: NSColor) {
        var segment: [NSPoint] = []
        func flush() {
            if segment.count > 1 {
                let path = HistoryRenderer.smoothPath(segment)
                path.lineWidth = line.width
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                color.setStroke()
                path.stroke()
            }
            segment = []
        }
        for (i, v) in line.norm.enumerated() {
            guard v.isFinite else { flush(); continue }
            segment.append(NSPoint(x: x(i), y: y(v)))
        }
        flush()
    }

    // MARK: hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isFrozen = true
        pausedLabel.isHidden = false
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        lastMouse = convert(event.locationInWindow, from: nil)
        updateTooltip()
    }

    override func mouseExited(with event: NSEvent) { endHover() }

    /// mouseExited isn't guaranteed (app switch, tab change, window losing
    /// key), so every refresh re-derives the hover from the real cursor.
    func syncHoverFromCursor() {
        guard let window, window.isVisible, NSApp.isActive, window.isKeyWindow,
              !isHiddenOrHasHiddenAncestor else { endHover(); return }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard bounds.contains(p) else { endHover(); return }
        lastMouse = p
        isFrozen = true
        pausedLabel.isHidden = false
        updateTooltip()
    }

    private func endHover() {
        lastMouse = nil
        isFrozen = false
        pausedLabel.isHidden = true
        updateTooltip()
    }

    private func updateTooltip() {
        guard let p = lastMouse, let (li, i) = hit(p) else {
            if tooltip.superview != nil { tooltip.removeFromSuperview() }
            setHighlight(nil)
            return
        }
        let line = lines[li]
        if tooltip.superview == nil { addSubview(tooltip) }
        tooltip.show(name: line.name, value: line.format(line.raw[i]),
                     time: times[i], color: line.color)
        position(tooltip, near: NSPoint(x: x(i), y: y(line.norm[i])))
        setHighlight(li)
    }

    private func setHighlight(_ li: Int?) {
        guard highlighted != li else { return }
        highlighted = li
        needsDisplay = true
    }

    /// The line nearest the pointer at the sample under it, within tolerance.
    private func hit(_ p: NSPoint) -> (line: Int, sample: Int)? {
        guard !times.isEmpty, colW > 0 else { return nil }
        let i = Int(((p.x - x(0)) / colW).rounded())
        guard i >= 0, i < times.count else { return nil }
        var best: (line: Int, distance: CGFloat)?
        for (li, line) in lines.enumerated() where i < line.norm.count {
            let v = line.norm[i]
            guard v.isFinite else { continue }
            let d = abs(p.y - y(v))
            if d <= Self.hitTolerance, d < (best?.distance ?? .infinity) { best = (li, d) }
        }
        return best.map { ($0.line, i) }
    }

    /// Offset from the point on the line, kept inside the card (it clips).
    private func position(_ view: NSView, near point: NSPoint) {
        let margin: CGFloat = 6
        var origin = NSPoint(x: point.x + 12, y: point.y + 12)
        origin.x = max(min(origin.x, bounds.maxX - view.frame.width - margin), bounds.minX + margin)
        origin.y = max(min(origin.y, bounds.maxY - view.frame.height - margin), bounds.minY + margin)
        view.setFrameOrigin(origin)
    }
}
