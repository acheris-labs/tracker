import AppKit

/// The Thermal tab: temperatures and fan speeds over time, two stacked
/// panes in the process tabs' footer style. Graphs only — the Energy tab
/// already ranks the processes doing the heating.
final class ThermalView: NSView {
    /// Fixed temperature scale, °C. Apple Silicon throttles a little above
    /// 100, so the top of the band is where trouble shows.
    static let tempRange: ClosedRange<Double> = 20...110

    private let groups: [ThermalGroup]
    private let fanCount: Int
    private let tempGraph = FooterGraphView(caption: "Temperature", colors: [.labelColor],
                                            mode: .lines)
    private let fanGraph = FooterGraphView(caption: "Fans", colors: [.labelColor],
                                           mode: .lines)
    private var tempChips: [LegendChip] = []
    private var fanChips: [LegendChip] = []
    private var fanAxis: [NSTextField] = []
    private var fanScale: Double = 0

    init(groups: [ThermalGroup], fanCount: Int, available: Bool) {
        self.groups = groups
        self.fanCount = fanCount
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        guard available else {
            Self.center(Self.note("Sensors unavailable"), in: self)
            return
        }

        tempChips = groups.map { LegendChip(name: $0.rawValue, color: .labelColor) }
        let tempPane = Self.pane(graph: tempGraph,
                                 axis: [Self.tempRange.upperBound,
                                        (Self.tempRange.lowerBound + Self.tempRange.upperBound) / 2,
                                        Self.tempRange.lowerBound].map { Self.axisLabel("\(Int($0))°") },
                                 chips: tempChips)

        let fanPane: NSView
        if fanCount > 0 {
            fanChips = (0..<fanCount).map { LegendChip(name: "Fan \($0 + 1)", color: .labelColor) }
            fanAxis = (0..<3).map { _ in Self.axisLabel("—") }
            fanPane = Self.pane(graph: fanGraph, axis: fanAxis, chips: fanChips)
        } else {
            let empty = NSView()
            empty.translatesAutoresizingMaskIntoConstraints = false
            Self.center(Self.note("This Mac has no fans"), in: empty)
            fanPane = FooterPane(content: empty, minWidth: 0, height: nil)
        }

        addSubview(tempPane)
        addSubview(fanPane)
        let pad: CGFloat = 16
        NSLayoutConstraint.activate([
            tempPane.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            tempPane.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            tempPane.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            fanPane.topAnchor.constraint(equalTo: tempPane.bottomAnchor, constant: 12),
            fanPane.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            fanPane.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            fanPane.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
            // Temperatures carry five lines; give them the larger share.
            tempPane.heightAnchor.constraint(equalTo: fanPane.heightAnchor, multiplier: 1.5),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func update(history: ThermalHistory) {
        let frames = history.frames
        guard let last = frames.last else { return }

        let lo = Self.tempRange.lowerBound, span = Self.tempRange.upperBound - lo
        tempGraph.setLayers(groups.map { g in
            frames.map { f in f.temps[g].map { ($0 - lo) / span } ?? .nan }
        })
        for (g, chip) in zip(groups, tempChips) {
            chip.setValue(last.temps[g].map { String(format: "%.0f °C", $0) } ?? "—")
        }

        guard fanCount > 0 else { return }
        let scale = frames.flatMap(\.fans).map(\.maxRPM).max() ?? 0
        guard scale > 0 else { return }
        if scale != fanScale {
            fanScale = scale
            for (label, v) in zip(fanAxis, [scale, scale / 2, 0]) {
                label.stringValue = Self.rpm(v)
            }
            fanGraph.guides = last.fans.map { $0.maxRPM / scale }
        }
        fanGraph.setLayers((0..<fanCount).map { i in
            frames.map { f in i < f.fans.count ? f.fans[i].rpm / scale : .nan }
        })
        for (i, chip) in fanChips.enumerated() where i < last.fans.count {
            let rpm = last.fans[i].rpm
            // Apple Silicon fans stop outright at light load; that's normal.
            chip.setValue(rpm < 1 ? "Off" : "\(Self.rpm(rpm)) RPM")
        }
    }

    // MARK: private

    private func applyColors() {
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
        tempGraph.colors = tempColors.isEmpty ? [.labelColor] : tempColors
        zip(tempChips, tempColors).forEach { $0.setColor($1) }

        let fanColors = [c.eUser, c.netRx].map { $0.onSurface(light: light) }
        fanGraph.colors = fanColors
        for (i, chip) in fanChips.enumerated() { chip.setColor(fanColors[i % fanColors.count]) }
    }

    private static func rpm(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "\(Int(v))"
    }

    /// Bordered pane: axis labels | graph | a column of chips, the way the
    /// Visualizations legend lists its series.
    private static func pane(graph: FooterGraphView, axis: [NSTextField],
                             chips: [LegendChip]) -> FooterPane {
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(graph)
        axis.forEach(content.addSubview)
        let legend = NSStackView(views: chips)
        legend.orientation = .vertical
        legend.alignment = .leading
        legend.spacing = 6
        legend.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(legend)

        let axisW: CGFloat = 52
        var cs: [NSLayoutConstraint] = [
            graph.topAnchor.constraint(equalTo: content.topAnchor),
            graph.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            graph.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: axisW + 6),
            graph.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            legend.leadingAnchor.constraint(equalTo: graph.trailingAnchor, constant: 20),
            legend.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            legend.topAnchor.constraint(equalTo: graph.topAnchor, constant: graph.graphInsetTop),
            legend.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
        ]
        // Top / middle / bottom of the plot area, which starts below the
        // graph's caption strip.
        let plot = NSLayoutGuide()
        content.addLayoutGuide(plot)
        cs += [
            plot.topAnchor.constraint(equalTo: graph.topAnchor, constant: graph.graphInsetTop),
            plot.bottomAnchor.constraint(equalTo: graph.bottomAnchor),
        ]
        let anchors = [plot.topAnchor, plot.centerYAnchor, plot.bottomAnchor]
        for (label, anchor) in zip(axis, anchors) {
            cs += [
                label.trailingAnchor.constraint(equalTo: graph.leadingAnchor, constant: -6),
                label.widthAnchor.constraint(equalToConstant: axisW),
                label.centerYAnchor.constraint(equalTo: anchor),
            ]
        }
        NSLayoutConstraint.activate(cs)
        return FooterPane(content: content, minWidth: 0, height: nil)
    }

    private static func axisLabel(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        l.textColor = .secondaryLabelColor
        l.alignment = .right
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    private static func note(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 13)
        l.textColor = .secondaryLabelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    private static func center(_ v: NSView, in parent: NSView) {
        parent.addSubview(v)
        NSLayoutConstraint.activate([
            v.centerXAnchor.constraint(equalTo: parent.centerXAnchor),
            v.centerYAnchor.constraint(equalTo: parent.centerYAnchor),
        ])
    }
}
