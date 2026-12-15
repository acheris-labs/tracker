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

        let span = r.upperBound - r.lowerBound
        chart.capacity = history.capacity
        chart.temps = groups.map { g in
            frames.map { f in f.temps[g].map { ($0 - r.lowerBound) / span } ?? .nan }
        }
        chart.fans = fanScale > 0 ? (0..<fanCount).map { i in
            frames.map { f in i < f.fans.count ? f.fans[i].rpm / fanScale : .nan }
        } : []
        chart.needsDisplay = true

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
        chart.tempColors = tempColors
        chart.fanColors = fanColors
        chart.needsDisplay = true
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

/// The card itself: system text background, rounded border, smoothed lines.
/// Each series is 0…1 of the card's height; NaN breaks the line.
private final class ThermalChartView: NSView {
    var temps: [[Double]] = []
    var fans: [[Double]] = []
    var tempColors: [NSColor] = []
    var fanColors: [NSColor] = []
    /// History slots across the card's width, so the span matches the
    /// Visualizations chart for the same duration setting.
    var capacity = 300

    override var isOpaque: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        applyBorderColor()
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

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

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        // Inset so a line at 0 or 1 isn't half-clipped by the card's edge.
        let plot = bounds.insetBy(dx: 0, dy: 3)
        // Fans first: thinner, behind the temperatures.
        for (i, series) in fans.enumerated() where !fanColors.isEmpty {
            stroke(series, in: plot, color: fanColors[i % fanColors.count], width: 1.5)
        }
        for (i, series) in temps.enumerated() where i < tempColors.count {
            stroke(series, in: plot, color: tempColors[i], width: 2.5)
        }
    }

    private func stroke(_ values: [Double], in rect: NSRect, color: NSColor, width: CGFloat) {
        let colW = rect.width / CGFloat(max(1, capacity))
        // Right-aligned: the newest sample sits at the right edge.
        let x0 = rect.maxX - CGFloat(values.count) * colW + colW / 2
        var segment: [NSPoint] = []
        func flush() {
            if segment.count > 1 {
                let path = HistoryRenderer.smoothPath(segment)
                path.lineWidth = width
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                color.setStroke()
                path.stroke()
            }
            segment = []
        }
        for (i, v) in values.enumerated() {
            guard v.isFinite else { flush(); continue }
            segment.append(NSPoint(x: x0 + CGFloat(i) * colW,
                                   y: rect.minY + CGFloat(min(1, max(0, v))) * rect.height))
        }
        flush()
    }
}
