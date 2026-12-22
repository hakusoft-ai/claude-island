import Foundation

/// How often the app re-reads the free live feed and redraws (Settings > Refresh > "How live
/// should it feel?"). Redraws only: the Anthropic cadence is separate and never changes with this.
public enum LiveSpeed: String, CaseIterable, Sendable, Codable {
    case realtime = "10s"
    case balanced = "30s"
    case relaxed = "1m"
    case calm = "5m"
    case minimal = "10m"

    public static let `default`: LiveSpeed = .balanced

    public var interval: TimeInterval {
        switch self {
        case .realtime: return 10
        case .balanced: return 30
        case .relaxed: return 60
        case .calm: return 300
        case .minimal: return 600
        }
    }

    /// Mono figure on the tile: "10 s", "1 min".
    public var figure: String {
        interval < 60 ? "\(Int(interval)) s" : "\(Int(interval / 60)) min"
    }

    public var name: String {
        switch self {
        case .realtime: return "Real-time"
        case .balanced: return "Balanced"
        case .relaxed: return "Relaxed"
        case .calm: return "Calm"
        case .minimal: return "Minimal"
        }
    }

    public var blurb: String {
        switch self {
        case .realtime: return "Closest to live. Reads one local file every 10 s."
        case .balanced: return "Default. Feels live without constant redraws."
        case .relaxed: return "Good on battery."
        case .calm: return "Glance-level freshness."
        case .minimal: return "Least activity. Countdowns still tick."
        }
    }

    /// Lit bars out of 7 on the tile's activity meter.
    public var activityBars: Int {
        switch self {
        case .realtime: return 7
        case .balanced: return 5
        case .relaxed: return 4
        case .calm: return 2
        case .minimal: return 1
        }
    }

    /// Timers may wake up to 10 % late so the system can batch them.
    public var tolerance: TimeInterval { interval * 0.1 }
}
