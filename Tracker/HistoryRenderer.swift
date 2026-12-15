import AppKit

struct HistoryFrame {
    let time: Date           // when sampled; hover tooltips report it
    let cpu: CPUFrame
    let gpu: Double
    let battery: Double      // 0..1; ignored when renderer.hasBattery == false
    let memory: Double       // 0..1
    let diskRead: Double     // bytes/sec
    let diskWrite: Double    // bytes/sec
    let netRx: Double        // bytes/sec
    let netTx: Double        // bytes/sec
    let swap: Double         // swap used / swap total, 0..1 (0 when no swap)
}

struct ChartColors {
    var pSys: NSColor
    var eSys: NSColor
    var pUser: NSColor
    var eUser: NSColor
    var gpu: NSColor
    var battery: NSColor
    var memory: NSColor
    var swap: NSColor
    var diskRead: NSColor
    var diskWrite: NSColor
    var netRx: NSColor
    var netTx: NSColor

    static let `default` = ChartColors(
        pSys:      NSColor(srgbRed: 0.95, green: 0.20, blue: 0.20, alpha: 1),
        eSys:      NSColor(srgbRed: 0.95, green: 0.55, blue: 0.10, alpha: 1),
        pUser:     NSColor(srgbRed: 0.20, green: 0.85, blue: 0.30, alpha: 1),
        eUser:     NSColor(srgbRed: 0.30, green: 0.62, blue: 1.00, alpha: 1),
        gpu:       NSColor(srgbRed: 0.70, green: 0.45, blue: 1.00, alpha: 1),
        battery:   NSColor(srgbRed: 1.00, green: 0.85, blue: 0.25, alpha: 1),
        memory:    NSColor(srgbRed: 0.92, green: 0.92, blue: 0.92, alpha: 1),
        swap:      NSColor(srgbRed: 0.80, green: 0.68, blue: 0.50, alpha: 1),
        // Hue-grouped bytes/sec palette: cool hues = inbound (read/rcvd),
        // warm hues = outbound (write/sent); disk saturated, network pale.
        diskRead:  NSColor(srgbRed: 0.10, green: 0.80, blue: 0.95, alpha: 1),
        diskWrite: NSColor(srgbRed: 1.00, green: 0.30, blue: 0.45, alpha: 1),
        netRx:     NSColor(srgbRed: 0.65, green: 0.90, blue: 1.00, alpha: 1),
        netTx:     NSColor(srgbRed: 1.00, green: 0.72, blue: 0.62, alpha: 1)
    )

    private static let keys = (
        pSys: "Color.pSys", eSys: "Color.eSys",
        pUser: "Color.pUser", eUser: "Color.eUser",
        gpu: "Color.gpu",
        battery: "Color.battery",
        memory: "Color.memory",
        swap: "Color.swap",
        diskRead: "Color.diskRead", diskWrite: "Color.diskWrite",
        netRx: "Color.netRx", netTx: "Color.netTx"
    )

    static func load() -> ChartColors {
        let d = UserDefaults.standard
        let def = ChartColors.default
        return ChartColors(
            pSys:      d.string(forKey: keys.pSys).flatMap(NSColor.fromHex) ?? def.pSys,
            eSys:      d.string(forKey: keys.eSys).flatMap(NSColor.fromHex) ?? def.eSys,
            pUser:     d.string(forKey: keys.pUser).flatMap(NSColor.fromHex) ?? def.pUser,
            eUser:     d.string(forKey: keys.eUser).flatMap(NSColor.fromHex) ?? def.eUser,
            gpu:       d.string(forKey: keys.gpu).flatMap(NSColor.fromHex) ?? def.gpu,
            battery:   d.string(forKey: keys.battery).flatMap(NSColor.fromHex) ?? def.battery,
            memory:    d.string(forKey: keys.memory).flatMap(NSColor.fromHex) ?? def.memory,
            swap:      d.string(forKey: keys.swap).flatMap(NSColor.fromHex) ?? def.swap,
            diskRead:  d.string(forKey: keys.diskRead).flatMap(NSColor.fromHex) ?? def.diskRead,
            diskWrite: d.string(forKey: keys.diskWrite).flatMap(NSColor.fromHex) ?? def.diskWrite,
            netRx:     d.string(forKey: keys.netRx).flatMap(NSColor.fromHex) ?? def.netRx,
            netTx:     d.string(forKey: keys.netTx).flatMap(NSColor.fromHex) ?? def.netTx
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(pSys.hexString,      forKey: ChartColors.keys.pSys)
        d.set(eSys.hexString,      forKey: ChartColors.keys.eSys)
        d.set(pUser.hexString,     forKey: ChartColors.keys.pUser)
        d.set(eUser.hexString,     forKey: ChartColors.keys.eUser)
        d.set(gpu.hexString,       forKey: ChartColors.keys.gpu)
        d.set(battery.hexString,   forKey: ChartColors.keys.battery)
        d.set(memory.hexString,    forKey: ChartColors.keys.memory)
        d.set(swap.hexString,      forKey: ChartColors.keys.swap)
        d.set(diskRead.hexString,  forKey: ChartColors.keys.diskRead)
        d.set(diskWrite.hexString, forKey: ChartColors.keys.diskWrite)
        d.set(netRx.hexString,     forKey: ChartColors.keys.netRx)
        d.set(netTx.hexString,     forKey: ChartColors.keys.netTx)
    }
}

extension NSColor {
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Nudge a colour toward white. Translucent fills over the near-black
    /// background read darker than the opaque original, so the palette gets
    /// lifted before it's drawn with alpha.
    func lifted(by amount: CGFloat) -> NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        func f(_ v: CGFloat) -> CGFloat { min(1, v + (1 - v) * amount) }
        return NSColor(srgbRed: f(c.redComponent), green: f(c.greenComponent),
                       blue: f(c.blueComponent), alpha: c.alphaComponent)
    }

    /// The mirror image of `lifted(by:)`, for the light chart: there a
    /// translucent fill reads *lighter* than the opaque original.
    func darkened(by amount: CGFloat) -> NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        func f(_ v: CGFloat) -> CGFloat { max(0, v * (1 - amount)) }
        return NSColor(srgbRed: f(c.redComponent), green: f(c.greenComponent),
                       blue: f(c.blueComponent), alpha: c.alphaComponent)
    }

    /// The palette is tuned for the near-black card; on a white one the pale
    /// members (memory's near-white, the network hues) disappear. Cap
    /// brightness — hard for near-neutral colours, which have no hue to carry
    /// them — and bump saturation a little so the hue grouping survives.
    /// Applied at draw time so custom colours get the same treatment.
    func legibleOnLight() -> NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let cap: CGFloat = s < 0.15 ? 0.45 : 0.78
        return NSColor(hue: h, saturation: min(1, s * 1.15),
                       brightness: min(b, cap), alpha: a)
    }

    /// The colour as drawn on the given surface (see `legibleOnLight`).
    func onSurface(light: Bool) -> NSColor { light ? legibleOnLight() : self }

    static func fromHex(_ s: String) -> NSColor? {
        var t = s
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        let r = CGFloat((v >> 16) & 0xFF) / 255.0
        let g = CGFloat((v >> 8)  & 0xFF) / 255.0
        let b = CGFloat( v        & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

/// The selectable traces, CPU stack included.
enum ChartTrace: String, CaseIterable {
    case cpu, gpu, battery, memory, swap, disk, network
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .battery: return "Battery"
        case .memory: return "Memory"
        case .swap: return "Swap"
        case .disk: return "Disk I/O"
        case .network: return "Network"
        }
    }
}

/// Which surface a trace set customizes.
enum TraceSurface { case dock, chart }

/// A single drawable series — finer-grained than ChartTrace (CPU has four,
/// disk and network two each). Used for legend-hover highlighting.
enum ChartSeries: Equatable {
    case pSys, eSys, pUser, eUser, gpu, battery, memory, swap
    case diskRead, diskWrite, netRx, netTx

    /// Spelled out for the hover tooltip, where there's no column header to
    /// lean on (the legend's own labels are abbreviated to fit its columns).
    var label: String {
        switch self {
        case .pSys:      return "P-core system"
        case .eSys:      return "E-core system"
        case .pUser:     return "P-core user"
        case .eUser:     return "E-core user"
        case .gpu:       return "GPU"
        case .battery:   return "Battery"
        case .memory:    return "Memory"
        case .swap:      return "Swap used"
        case .diskRead:  return "Disk read"
        case .diskWrite: return "Disk write"
        case .netRx:     return "Network received"
        case .netTx:     return "Network sent"
        }
    }
}

/// What a point in the chart resolved to: one series, the sample under the
/// cursor, and where its line sits so a tooltip can be anchored to it.
struct ChartHit: Equatable {
    enum Unit { case percent, bytesPerSecond }
    let series: ChartSeries
    let color: NSColor       // as drawn, appearance-adjusted
    let value: Double        // percent (0…100) or bytes/sec, per `unit`
    let unit: Unit
    let time: Date
    let point: NSPoint       // on the line, in the chart's coordinates
}

final class HistoryRenderer {
    // Storage holds up to `maxStorage` recent samples; two independent view
    // windows select how many of the most recent samples each surface draws:
    // the dock icon short ("what's happening right now"), the chart window
    // long (up to an hour). Resizing either never loses data.
    static let maxStorage: Int = 3600

    private var frames: [HistoryFrame]
    private var head: Int = 0
    private var count: Int = 0

    private(set) var iconCapacity: Int    // dock icon window (samples = seconds at 1 Hz)
    private(set) var chartCapacity: Int   // chart window view
    /// Window used by the draw helpers; set on entry to draw()/diskScaleMax().
    private var activeWindow: Int = 8
    /// Whether the surface being drawn is light; set on entry to draw().
    private var lightMode: Bool = false

    private let pointSize = NSSize(width: 128, height: 128)
    private let pixelScale: CGFloat = 2

    // Translucency tuning for the smoothed (Chart window) rendering. The
    // menu-bar image stays opaque — at 128px alpha just reads as mud.
    private static let bandAlphaTop: CGFloat = 0.80     // alpha at a band's top edge
    private static let bandAlphaBottom: CGFloat = 0.30  // alpha at its bottom edge
    private static let bandLift: CGFloat = 0.15         // brightness compensation
    private static let bandEdgeWidth: CGFloat = 1.25
    private static let gpuGlowDepth: CGFloat = 0.18     // glow depth, fraction of chart height
    private static let gpuGlowPeak: CGFloat = 0.42      // glow alpha immediately under the line
    private static let gpuGlowLayers = 16

    private let pWeight: Double
    private let eWeight: Double
    let hasBattery: Bool
    var colors: ChartColors
    // Independent per-surface trace sets: the dock icon usually wants the
    // short "right now" essentials, the chart the full picture.
    var iconTraces: Set<ChartTrace> = [.cpu, .gpu]
    var chartTraces: Set<ChartTrace> = [.cpu, .gpu]

    /// While set, the chart draws this series at full strength and dims the
    /// rest (legend hover). The dock icon ignores it.
    var highlightedSeries: ChartSeries?

    /// The series' colour as drawn: adjusted for a light surface, then dimmed
    /// toward the background when another series is highlighted. Blending (not
    /// alpha) keeps the band-alpha math intact.
    private func seriesColor(_ base: NSColor, _ series: ChartSeries,
                             smoothed: Bool) -> NSColor {
        let c = base.onSurface(light: lightMode)
        guard smoothed, let h = highlightedSeries, h != series else { return c }
        return Self.ghost(c, light: lightMode)
    }

    /// A series that isn't the hovered one: nearly extinguished — heavy blend
    /// toward a neutral near the background plus an alpha cut, so even bright
    /// hues recede. Shared with the Thermal chart.
    static func ghost(_ c: NSColor, light: Bool) -> NSColor {
        let neutral = NSColor(white: light ? 0.80 : 0.25, alpha: 1)
        let ghost = c.blended(withFraction: 0.88, of: neutral) ?? c
        return ghost.withAlphaComponent(0.55)
    }

    init(iconCapacity: Int, chartCapacity: Int, numP: Int, numE: Int,
         hasBattery: Bool, colors: ChartColors) {
        self.colors = colors
        self.hasBattery = hasBattery
        self.iconCapacity = max(8, min(Self.maxStorage, iconCapacity))
        self.chartCapacity = max(8, min(Self.maxStorage, chartCapacity))
        self.activeWindow = self.iconCapacity
        self.frames = Array(repeating: HistoryFrame(time: Date(),
                                                    cpu: CPUFrame(), gpu: 0, battery: 0,
                                                    memory: 0,
                                                    diskRead: 0, diskWrite: 0,
                                                    netRx: 0, netTx: 0, swap: 0),
                            count: Self.maxStorage)
        let total = max(1, numP + numE)
        self.pWeight = Double(numP) / Double(total)
        self.eWeight = Double(numE) / Double(total)
    }

    func resizeIcon(capacity newCapacity: Int) {
        iconCapacity = max(8, min(Self.maxStorage, newCapacity))
    }

    func resizeChart(capacity newCapacity: Int) {
        chartCapacity = max(8, min(Self.maxStorage, newCapacity))
    }

    func append(cpu: CPUFrame, gpu: Double, battery: Double, memory: Double,
                diskRead: Double, diskWrite: Double,
                netRx: Double = 0, netTx: Double = 0, swap: Double = 0) {
        frames[head] = HistoryFrame(time: Date(),
                                    cpu: cpu, gpu: gpu, battery: battery,
                                    memory: memory,
                                    diskRead: diskRead, diskWrite: diskWrite,
                                    netRx: netRx, netTx: netTx, swap: swap)
        head = (head + 1) % Self.maxStorage
        totalAppended += 1
        if count < Self.maxStorage { count += 1 }
    }

    /// Samples appended since launch — the clock the chart's freeze is
    /// measured against (`count` saturates once storage is full).
    private var totalAppended: Int = 0
    /// While set, the chart window renders the history as it stood at this
    /// sample count, so a hovered point doesn't crawl out from under the
    /// cursor. The dock icon ignores it and keeps scrolling.
    private var frozenAt: Int?

    /// Freeze/unfreeze the chart's view of the history (`freezeChart(false)`
    /// snaps back to live).
    func freezeChart(_ on: Bool) {
        frozenAt = on ? (frozenAt ?? totalAppended) : nil
    }

    var isChartFrozen: Bool { frozenAt != nil }

    /// Whether the surface being drawn is the chart window; set on entry to
    /// draw()/hitTest(), like `activeWindow`.
    private var chartSurface = false

    /// How many samples behind live the current surface is drawing.
    private func lag() -> Int {
        // Only the chart freezes; the dock icon always draws the newest data.
        guard chartSurface, let frozen = frozenAt else { return 0 }
        return max(0, min(totalAppended - frozen, Self.maxStorage - 1))
    }

    private func visibleCount() -> Int {
        return max(0, min(count - lag(), activeWindow))
    }

    /// Index in `frames` for the i-th visible sample (0 = oldest visible).
    private func visibleIndex(_ i: Int) -> Int {
        let visible = visibleCount()
        return (head - lag() - visible + i + Self.maxStorage * 2) % Self.maxStorage
    }

    /// Bottom of the shared logarithmic bytes/sec scale — rates at or below
    /// this sit on the baseline.
    static let byteScaleMinRate: Double = 1024

    /// Top of the shared logarithmic bytes/sec scale: the visible-window max
    /// across every shown bytes/sec series (disk r/w, network rx/tx), floor
    /// 1 MiB/s. Log lets wildly different families share one honest axis.
    func byteScaleMax() -> Double {
        activeWindow = chartCapacity   // the chart's right axis uses this
        chartSurface = true
        return byteScaleMax(visible: visibleCount(), traces: chartTraces)
    }

    private func byteScaleMax(visible: Int, traces: Set<ChartTrace>) -> Double {
        var maxRate: Double = 1_048_576
        for i in 0..<visible {
            let f = frames[visibleIndex(i)]
            if traces.contains(.disk) {
                if f.diskRead > maxRate  { maxRate = f.diskRead }
                if f.diskWrite > maxRate { maxRate = f.diskWrite }
            }
            if traces.contains(.network) {
                if f.netRx > maxRate { maxRate = f.netRx }
                if f.netTx > maxRate { maxRate = f.netTx }
            }
        }
        return maxRate
    }

    /// 0…1 position of a rate on the shared log scale.
    private static func logNorm(_ v: Double, maxRate: Double) -> Double {
        guard v > byteScaleMinRate else { return 0 }
        let denom = log(maxRate / byteScaleMinRate)
        guard denom > 0 else { return 0 }
        return min(1.0, log(v / byteScaleMinRate) / denom)
    }

    /// How close (in points) the cursor has to be to a line to hover it.
    /// Generous on purpose: these are 1–2.5pt splines, and anything tighter
    /// makes the reading a game of skill.
    private static let hitTolerance: CGFloat = 12
    /// The distance credited to being inside a CPU band. Non-zero so a line
    /// crossing the stack still wins when the cursor is right on it.
    private static let bandHitDistance: CGFloat = 3

    /// The series under `p`, or nil when the cursor isn't on anything — the
    /// tooltip only appears over an actual line (or inside a CPU band). Uses
    /// the same geometry as `draw`, for the chart window's window and traces.
    func hitTest(at p: NSPoint, in rect: NSRect, light: Bool) -> ChartHit? {
        activeWindow = chartCapacity
        chartSurface = true
        let visible = visibleCount()
        guard visible > 1, rect.width > 0, rect.height > 0 else { return nil }

        let colW = rect.width / CGFloat(activeWindow)
        let xOffset = rect.width - CGFloat(visible) * colW
        let i = Int(((p.x - rect.minX - xOffset - colW / 2) / colW).rounded())
        guard i >= 0, i < visible else { return nil }

        let f = frames[visibleIndex(i)]
        let x = rect.minX + xOffset + CGFloat(i) * colW + colW / 2
        let baseY = rect.minY
        let H = rect.height
        var best: (distance: CGFloat, hit: ChartHit)?

        func offer(_ series: ChartSeries, _ base: NSColor, value: Double,
                   unit: ChartHit.Unit, y: CGFloat, distance: CGFloat) {
            guard distance <= Self.hitTolerance else { return }
            if let b = best, b.distance <= distance { return }
            best = (distance, ChartHit(series: series,
                                       color: base.onSurface(light: light),
                                       value: value, unit: unit, time: f.time,
                                       point: NSPoint(x: x, y: y)))
        }

        /// A plotted line: hit when the cursor is near it. Zero-valued samples
        /// are skipped because drawLine leaves a gap there rather than a line.
        func line(_ series: ChartSeries, _ base: NSColor, value: Double,
                  unit: ChartHit.Unit, norm: Double) {
            guard norm > 0.001 else { return }
            let y = baseY + CGFloat(norm) * H
            offer(series, base, value: value, unit: unit, y: y,
                  distance: abs(p.y - y))
        }

        if chartTraces.contains(.battery), hasBattery {
            line(.battery, colors.battery, value: f.battery * 100,
                 unit: .percent, norm: f.battery)
        }
        if chartTraces.contains(.memory) {
            line(.memory, colors.memory, value: f.memory * 100,
                 unit: .percent, norm: f.memory)
        }
        if chartTraces.contains(.swap) {
            line(.swap, colors.swap, value: f.swap * 100,
                 unit: .percent, norm: f.swap)
        }
        if chartTraces.contains(.disk) || chartTraces.contains(.network) {
            let maxRate = byteScaleMax(visible: visible, traces: chartTraces)
            if chartTraces.contains(.network) {
                line(.netRx, colors.netRx, value: f.netRx, unit: .bytesPerSecond,
                     norm: Self.logNorm(f.netRx, maxRate: maxRate))
                line(.netTx, colors.netTx, value: f.netTx, unit: .bytesPerSecond,
                     norm: Self.logNorm(f.netTx, maxRate: maxRate))
            }
            if chartTraces.contains(.disk) {
                line(.diskRead, colors.diskRead, value: f.diskRead,
                     unit: .bytesPerSecond,
                     norm: Self.logNorm(f.diskRead, maxRate: maxRate))
                line(.diskWrite, colors.diskWrite, value: f.diskWrite,
                     unit: .bytesPerSecond,
                     norm: Self.logNorm(f.diskWrite, maxRate: maxRate))
            }
        }
        if chartTraces.contains(.gpu) {
            line(.gpu, colors.gpu, value: f.gpu * 100, unit: .percent, norm: f.gpu)
        }
        if chartTraces.contains(.cpu) {
            // Filled bands, so anywhere inside one counts as being on it. The
            // reported value is the group's own utilization (what the legend
            // shows); the band's *height* is that weighted by core share.
            let bands: [(ChartSeries, NSColor, Double, Double)] = [
                (.pSys,  colors.pSys,  f.cpu.pSys,  f.cpu.pSys  * pWeight),
                (.eSys,  colors.eSys,  f.cpu.eSys,  f.cpu.eSys  * eWeight),
                (.pUser, colors.pUser, f.cpu.pUser, f.cpu.pUser * pWeight),
                (.eUser, colors.eUser, f.cpu.eUser, f.cpu.eUser * eWeight),
            ]
            var lower = baseY
            for (series, color, value, share) in bands {
                let upper = lower + CGFloat(share) * H
                defer { lower = upper }
                guard upper - lower > 0.5 else { continue }
                // Inside the band, or grazing the bright edge stroke drawn
                // along its top — thin bands are otherwise almost unhittable.
                let distance = (p.y >= lower && p.y <= upper)
                    ? Self.bandHitDistance
                    : abs(p.y - upper)
                offer(series, color, value: value * 100, unit: .percent,
                      y: upper, distance: distance)
            }
        }
        return best?.hit
    }

    func render() -> NSImage {
        let pixelW = Int(pointSize.width * pixelScale)
        let pixelH = Int(pointSize.height * pixelScale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW, pixelsHigh: pixelH,
            bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB,
            bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 32
        ) else {
            return NSImage(size: pointSize)
        }
        rep.size = pointSize

        let prevCtx = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.current = prevCtx }

        // No view to inherit an appearance from; the Dock is system chrome, so
        // the tile follows System Settings rather than the app's override.
        draw(in: NSRect(origin: .zero, size: pointSize),
             light: AppearanceMode.systemIsLight)

        let image = NSImage(size: pointSize)
        image.addRepresentation(rep)
        return image
    }

    /// `light` selects the palette treatment and the dock icon's card colour;
    /// the chart card uses the system text background either way, so it tracks
    /// the appearance like the process tables do.
    func draw(in rect: NSRect, smoothed: Bool = false, light: Bool = false) {
        // smoothed == the chart window; crisp == the dock icon.
        activeWindow = smoothed ? chartCapacity : iconCapacity
        chartSurface = smoothed
        lightMode = light
        let traces = smoothed ? chartTraces : iconTraces
        let background: NSColor = smoothed
            ? .textBackgroundColor
            : NSColor(white: light ? 0.97 : 0.04, alpha: 1)
        background.setFill()
        rect.fill()

        let inner = rect
        NSGraphicsContext.current?.cgContext.saveGState()
        NSGraphicsContext.current?.cgContext.clip(to: inner)

        let H = inner.height
        let W = inner.width
        let colW = W / CGFloat(activeWindow)
        let visible = visibleCount()

        // Two y-axes share the full drawable area:
        //   - 0..100% metrics (CPU bars, memory/battery/GPU lines) use cpuH.
        //   - Disk read/write use the same height but with an independent
        //     auto-scale, drawn behind the CPU bars so the bars stay dominant.
        let cpuH = H

        // Stack order bottom-to-top: pSys, eSys, pUser, eUser.
        // Each band weighted by its group's share of total cores so the
        // full-height stack corresponds to 100% system-wide CPU.
        let pSysColor = colors.pSys
        let eSysColor = colors.eSys
        let pUsrColor = colors.pUser
        let eUsrColor = colors.eUser

        // Right-align the visible window so the newest sample sits at the
        // right edge even when we have fewer samples than the view width.
        let xOffset = W - CGFloat(visible) * colW

        // Lines drawn BEFORE bars (memory, disk) sit behind the CPU stack.
        // GPU: behind the translucent stack in the smoothed chart (it shows
        // through), on top in the opaque menu-bar image so it stays visible
        // at high CPU load.
        if visible > 1 {
            if traces.contains(.battery), hasBattery {
                drawLine(visible: visible, xOffset: xOffset, colW: colW,
                         bandY: inner.minY, bandH: cpuH,
                         color: seriesColor(colors.battery, .battery, smoothed: smoothed),
                         smoothed: smoothed) { $0.battery }
            }
            if traces.contains(.memory) {
                drawLine(visible: visible, xOffset: xOffset, colW: colW,
                         bandY: inner.minY, bandH: cpuH,
                         color: seriesColor(colors.memory, .memory, smoothed: smoothed),
                         smoothed: smoothed) { $0.memory }
            }
            if traces.contains(.swap) {
                // Swap used as a fraction of swap total — rides the left
                // percentage axis; flat zero while the system has no swap.
                drawLine(visible: visible, xOffset: xOffset, colW: colW,
                         bandY: inner.minY, bandH: cpuH,
                         color: seriesColor(colors.swap, .swap, smoothed: smoothed),
                         smoothed: smoothed) { $0.swap }
            }
            // Disk and network share one LOGARITHMIC bytes/sec scale: linear
            // sharing would let either family's burst flatten the other, and
            // separate scales made same-unit lines incomparable.
            if traces.contains(.disk) || traces.contains(.network) {
                let maxRate = byteScaleMax(visible: visible, traces: traces)
                if traces.contains(.network) {
                    drawLine(visible: visible, xOffset: xOffset, colW: colW,
                             bandY: inner.minY, bandH: cpuH,
                             color: seriesColor(colors.netRx, .netRx, smoothed: smoothed),
                             lineWidth: 1.25, smoothed: smoothed) {
                        Self.logNorm($0.netRx, maxRate: maxRate)
                    }
                    drawLine(visible: visible, xOffset: xOffset, colW: colW,
                             bandY: inner.minY, bandH: cpuH,
                             color: seriesColor(colors.netTx, .netTx, smoothed: smoothed),
                             lineWidth: 1.25, smoothed: smoothed) {
                        Self.logNorm($0.netTx, maxRate: maxRate)
                    }
                }
                if traces.contains(.disk) {
                    drawLine(visible: visible, xOffset: xOffset, colW: colW,
                             bandY: inner.minY, bandH: cpuH,
                             color: seriesColor(colors.diskRead, .diskRead, smoothed: smoothed),
                             lineWidth: 1.25, smoothed: smoothed) {
                        Self.logNorm($0.diskRead, maxRate: maxRate)
                    }
                    drawLine(visible: visible, xOffset: xOffset, colW: colW,
                             bandY: inner.minY, bandH: cpuH,
                             color: seriesColor(colors.diskWrite, .diskWrite, smoothed: smoothed),
                             lineWidth: 1.25, smoothed: smoothed) {
                        Self.logNorm($0.diskWrite, maxRate: maxRate)
                    }
                }
            }
        }

        if visible > 1, traces.contains(.gpu), smoothed {
            drawLine(visible: visible, xOffset: xOffset, colW: colW,
                     bandY: inner.minY, bandH: cpuH,
                     color: seriesColor(colors.gpu, .gpu, smoothed: true),
                     smoothed: true,
                     glowDepth: Self.gpuGlowDepth) { $0.gpu }
        }

        if traces.contains(.cpu), smoothed {
            drawCPUArea(visible: visible, xOffset: xOffset, colW: colW,
                        baseY: inner.minY, cpuH: cpuH,
                        colors: [seriesColor(pSysColor, .pSys, smoothed: true),
                                 seriesColor(eSysColor, .eSys, smoothed: true),
                                 seriesColor(pUsrColor, .pUser, smoothed: true),
                                 seriesColor(eUsrColor, .eUser, smoothed: true)])
        } else if traces.contains(.cpu) {
            // Opaque bars, but still appearance-adjusted (no highlight dimming
            // applies here — smoothed: false).
            let barPSys = seriesColor(pSysColor, .pSys,  smoothed: false)
            let barESys = seriesColor(eSysColor, .eSys,  smoothed: false)
            let barPUsr = seriesColor(pUsrColor, .pUser, smoothed: false)
            let barEUsr = seriesColor(eUsrColor, .eUser, smoothed: false)
            for i in 0..<visible {
                let f = frames[visibleIndex(i)]
                let x = inner.minX + xOffset + CGFloat(i) * colW

                let pSys = CGFloat(f.cpu.pSys * pWeight) * cpuH
                let eSys = CGFloat(f.cpu.eSys * eWeight) * cpuH
                let pUsr = CGFloat(f.cpu.pUser * pWeight) * cpuH
                let eUsr = CGFloat(f.cpu.eUser * eWeight) * cpuH

                var y = inner.minY
                barPSys.setFill()
                NSRect(x: x, y: y, width: colW, height: pSys).fill()
                y += pSys
                barESys.setFill()
                NSRect(x: x, y: y, width: colW, height: eSys).fill()
                y += eSys
                barPUsr.setFill()
                NSRect(x: x, y: y, width: colW, height: pUsr).fill()
                y += pUsr
                barEUsr.setFill()
                NSRect(x: x, y: y, width: colW, height: eUsr).fill()
            }
        }

        if visible > 1, traces.contains(.gpu), !smoothed {
            drawLine(visible: visible, xOffset: xOffset, colW: colW,
                     bandY: inner.minY, bandH: cpuH,
                     color: seriesColor(colors.gpu, .gpu, smoothed: false),
                     smoothed: false) { $0.gpu }
        }

        NSGraphicsContext.current?.cgContext.restoreGState()
    }

    private func drawLine(visible: Int, xOffset: CGFloat, colW: CGFloat,
                          bandY: CGFloat, bandH: CGFloat, color: NSColor,
                          lineWidth: CGFloat = 2.5, smoothed: Bool = false,
                          glowDepth: CGFloat = 0,
                          value: (HistoryFrame) -> Double) {
        // Split into contiguous non-zero segments; idle stretches leave a gap
        // rather than a baseline line.
        var segments: [[NSPoint]] = []
        var cur: [NSPoint] = []
        for i in 0..<visible {
            let v = value(frames[visibleIndex(i)])
            if v <= 0.001 {
                if !cur.isEmpty { segments.append(cur); cur = [] }
                continue
            }
            let x = xOffset + CGFloat(i) * colW + colW / 2
            let y = bandY + CGFloat(v) * bandH
            cur.append(NSPoint(x: x, y: y))
        }
        if !cur.isEmpty { segments.append(cur) }

        for seg in segments {
            let path = smoothed ? Self.smoothPath(seg) : Self.straightPath(seg)
            if glowDepth > 0, seg.count > 1 {
                Self.drawGlow(under: path, points: seg, baseY: bandY,
                              depth: bandH * glowDepth, color: color)
            }
            color.setStroke()
            path.lineWidth = lineWidth
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            path.stroke()
        }
    }

    /// Filled, smoothed stacked CPU area, drawn translucent so the GPU trace
    /// behind it shows through. Each band is a ribbon between its own lower and
    /// upper cumulative boundary — NOT filled down to the baseline — because
    /// overlapping translucent fills would composite and muddy every colour.
    /// A brighter opaque stroke along each top edge keeps thin bands legible.
    private func drawCPUArea(visible: Int, xOffset: CGFloat, colW: CGFloat,
                             baseY: CGFloat, cpuH: CGFloat, colors bandColors: [NSColor]) {
        guard visible > 1 else { return }
        var tops = [[NSPoint]](repeating: [], count: 5)  // tops[k] = top after k bands
        for i in 0..<visible {
            let f = frames[visibleIndex(i)]
            let x = xOffset + CGFloat(i) * colW + colW / 2
            let y1 = baseY + CGFloat(f.cpu.pSys  * pWeight) * cpuH
            let y2 = y1   + CGFloat(f.cpu.eSys  * eWeight) * cpuH
            let y3 = y2   + CGFloat(f.cpu.pUser * pWeight) * cpuH
            let y4 = y3   + CGFloat(f.cpu.eUser * eWeight) * cpuH
            tops[0].append(NSPoint(x: x, y: baseY))
            tops[1].append(NSPoint(x: x, y: y1))
            tops[2].append(NSPoint(x: x, y: y2))
            tops[3].append(NSPoint(x: x, y: y3))
            tops[4].append(NSPoint(x: x, y: y4))
        }
        for k in 1...4 {
            // Alpha pulls a fill toward the background, so compensate away
            // from it: lift toward white on the dark card, darken on the light.
            let c = lightMode ? bandColors[k - 1].darkened(by: Self.bandLift)
                              : bandColors[k - 1].lifted(by: Self.bandLift)
            Self.fillVertical(Self.ribbon(upper: tops[k], lower: tops[k - 1]),
                              top: c.withAlphaComponent(Self.bandAlphaTop),
                              bottom: c.withAlphaComponent(Self.bandAlphaBottom))
            let edge = Self.smoothPath(tops[k])
            c.setStroke()
            edge.lineWidth = Self.bandEdgeWidth
            edge.lineJoinStyle = .round
            edge.stroke()
        }
    }

    /// Closed path bounded above by `upper` and below by `lower`, as ONE
    /// subpath. Both boundaries are appended into the same subpath rather than
    /// via `append(_:)` — appending a path starts a fresh subpath (it carries
    /// its own moveTo), which leaves the upper boundary open and fills it
    /// closed along a diagonal from its last point back to its first.
    private static func ribbon(upper: [NSPoint], lower: [NSPoint]) -> NSBezierPath {
        guard !lower.isEmpty else { return smoothPath(upper) }
        let path = NSBezierPath()
        appendSmooth(upper, to: path, startingWithMove: true)
        appendSmooth(lower.reversed(), to: path, startingWithMove: false)
        path.close()
        return path
    }

    /// Fill a path with a vertical gradient spanning its own bounds.
    private static func fillVertical(_ path: NSBezierPath, top: NSColor, bottom: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let b = path.bounds
        // Degenerate (all-zero) band: a gradient over zero height draws nothing.
        guard b.height > 0.5, let gradient = NSGradient(starting: bottom, ending: top) else {
            top.setFill()
            path.fill()
            return
        }
        ctx.saveGState()
        path.addClip()
        gradient.draw(from: NSPoint(x: b.midX, y: b.minY),
                      to: NSPoint(x: b.midX, y: b.maxY), options: [])
        ctx.restoreGState()
    }

    /// Soft fill hanging a fixed depth below a line: progressively wider strokes
    /// along the curve, clipped to the area beneath it. Following the curve
    /// matters — a single linear gradient keys off the line's maximum, so any
    /// lower excursion falls past the gradient's end stop and gets no fill at
    /// all. Stacking strokes also avoids the seams a per-column gradient leaves.
    private static func drawGlow(under path: NSBezierPath, points: [NSPoint],
                                 baseY: CGFloat, depth: CGFloat, color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              depth > 0, let first = points.first, let last = points.last else { return }
        let area = path.copy() as! NSBezierPath
        area.line(to: NSPoint(x: last.x, y: baseY))
        area.line(to: NSPoint(x: first.x, y: baseY))
        area.close()

        ctx.saveGState()
        area.addClip()
        // Per-layer alpha solved so `layers` composites reach gpuGlowPeak.
        let layerAlpha = 1 - pow(1 - gpuGlowPeak, 1 / CGFloat(gpuGlowLayers))
        color.withAlphaComponent(layerAlpha).setStroke()
        let glow = path.copy() as! NSBezierPath
        glow.lineJoinStyle = .round
        glow.lineCapStyle = .round
        for i in 0..<gpuGlowLayers {
            let t = CGFloat(i + 1) / CGFloat(gpuGlowLayers)
            glow.lineWidth = 2 * depth * t * t   // quadratic: tighter near the line
            glow.stroke()
        }
        ctx.restoreGState()
    }

    private static func straightPath(_ pts: [NSPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        for (i, p) in pts.enumerated() {
            if i == 0 { path.move(to: p) } else { path.line(to: p) }
        }
        return path
    }

    /// Catmull-Rom spline through the points, expressed as cubic bezier curves.
    static func smoothPath(_ pts: [NSPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        appendSmooth(pts, to: path, startingWithMove: true)
        return path
    }

    /// Append the spline through `pts` to `path`. With `startingWithMove` false
    /// it connects to the current point with a line first, keeping everything
    /// in one subpath — see `ribbon(upper:lower:)`.
    private static func appendSmooth(_ pts: [NSPoint], to path: NSBezierPath,
                                     startingWithMove: Bool) {
        func begin(_ p: NSPoint) {
            if startingWithMove { path.move(to: p) } else { path.line(to: p) }
        }
        guard pts.count > 1 else {
            if let p = pts.first { begin(p) }
            return
        }
        if pts.count == 2 {
            begin(pts[0]); path.line(to: pts[1]); return
        }
        begin(pts[0])
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)]
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = NSPoint(x: p1.x + (p2.x - p0.x) / 6.0,
                             y: p1.y + (p2.y - p0.y) / 6.0)
            let c2 = NSPoint(x: p2.x - (p3.x - p1.x) / 6.0,
                             y: p2.y - (p3.y - p1.y) / 6.0)
            path.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
    }
}
