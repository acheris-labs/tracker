import Foundation

/// The temperature lines the Thermal tab draws. Each is the mean of every SMC
/// key with its prefix — prefixes hold across Apple Silicon generations, so
/// there's no per-chip table to keep up to date.
enum ThermalGroup: String, CaseIterable {
    case cpu = "CPU", gpu = "GPU", ssd = "SSD", battery = "Battery", air = "Air"

    var prefix: String {
        switch self {
        case .cpu:     return "Tp"
        case .gpu:     return "Tg"
        case .ssd:     return "TH"
        case .battery: return "TB"
        case .air:     return "Ta"
        }
    }
}

struct FanReading {
    let rpm: Double
    let maxRPM: Double
}

struct ThermalFrame {
    let time: Date
    /// A group is absent when none of its keys gave a plausible reading.
    let temps: [ThermalGroup: Double]
    let fans: [FanReading]
}

final class ThermalSampler {
    /// Readings outside this are not temperatures: parked CPU cores report a
    /// stale 5–9 °C, and some `Ta0*` keys sit at a constant 9.5.
    static let plausible: ClosedRange<Double> = 15...115
    /// At idle every CPU sensor can be parked at once (a third of ticks on an
    /// M2 Pro). Temperatures move slowly, so the last good reading stands in
    /// for this long before the line breaks.
    static let holdSeconds: TimeInterval = 30

    private var lastGood: [ThermalGroup: (value: Double, time: Date)] = [:]

    private let smc: SMC?
    private let keys: [ThermalGroup: [String]]
    let fanCount: Int

    /// The SMC opened *and* has temperature keys; a future macOS that lets us
    /// open it but answers nothing gets the "Sensors unavailable" note too.
    var isAvailable: Bool { smc != nil && !availableGroups.isEmpty }
    /// Groups this Mac has sensors for, in display order.
    var availableGroups: [ThermalGroup] {
        ThermalGroup.allCases.filter { !(keys[$0] ?? []).isEmpty }
    }

    init() {
        smc = SMC()
        var keys: [ThermalGroup: [String]] = [:]
        if let smc {
            let all = smc.allKeys()
            for g in ThermalGroup.allCases {
                // Only keys that read as floats now; the rest never will.
                keys[g] = all.filter { $0.hasPrefix(g.prefix) && smc.float($0) != nil }
            }
        }
        self.keys = keys
        fanCount = Int(smc?.uint8("FNum") ?? 0)
        NSLog("thermal: smc=%@ fans=%d keys=%@", smc == nil ? "no" : "yes", fanCount,
              ThermalGroup.allCases.map { "\($0.rawValue):\(keys[$0]?.count ?? 0)" }
                  .joined(separator: " "))
    }

    func sample() -> ThermalFrame {
        let now = Date()
        guard let smc else { return ThermalFrame(time: now, temps: [:], fans: []) }
        var temps: [ThermalGroup: Double] = [:]
        for (g, ks) in keys {
            let vals = ks.compactMap { smc.float($0).map(Double.init) }
                .filter { Self.plausible.contains($0) }
            if !vals.isEmpty {
                let mean = vals.reduce(0, +) / Double(vals.count)
                temps[g] = mean
                lastGood[g] = (mean, now)
            } else if let held = lastGood[g], now.timeIntervalSince(held.time) <= Self.holdSeconds {
                temps[g] = held.value
            }
        }
        let fans = (0..<fanCount).map { i in
            FanReading(rpm: Double(smc.float("F\(i)Ac") ?? 0),
                       maxRPM: Double(smc.float("F\(i)Mx") ?? 0))
        }
        return ThermalFrame(time: now, temps: temps, fans: fans)
    }
}

/// The last `capacity` frames, oldest first.
final class ThermalHistory {
    private(set) var frames: [ThermalFrame] = []
    /// Also the chart's x-span: one column per slot, like Visualizations.
    private(set) var capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity) }

    func append(_ f: ThermalFrame) {
        frames.append(f)
        trim()
    }

    func resize(capacity: Int) {
        self.capacity = max(1, capacity)
        trim()
    }

    private func trim() {
        if frames.count > capacity { frames.removeFirst(frames.count - capacity) }
    }
}

/// °C or °F, picked in Preferences. Sensors and history stay in °C; this is
/// display only.
enum TemperatureUnit: String, CaseIterable {
    case celsius, fahrenheit

    static let key = "TemperatureUnit"

    var label: String { self == .celsius ? "°C" : "°F" }

    static func load() -> TemperatureUnit {
        UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .celsius
    }

    func save() { UserDefaults.standard.set(rawValue, forKey: Self.key) }

    func convert(_ celsius: Double) -> Double {
        self == .celsius ? celsius : celsius * 9 / 5 + 32
    }

    /// "42 °C" / "108 °F"
    func format(_ celsius: Double) -> String {
        String(format: "%.0f %@", convert(celsius), label)
    }

    /// Axis tick: "110°" / "230°"
    func axis(_ celsius: Double) -> String {
        String(format: "%.0f°", convert(celsius))
    }
}
