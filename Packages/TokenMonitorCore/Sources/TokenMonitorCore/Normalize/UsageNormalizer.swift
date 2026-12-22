import Foundation

/// Result of turning a 200 body into windows. Identity and plan are attached by the caller.
public struct NormalizedUsage: Sendable, Equatable {
    public let windows: [UsageWindow]
    public let spend: Spend?
    public let warnings: [String]
}

public enum NormalizeError: Error, Equatable, Sendable {
    /// A body that is not JSON, or an object with nothing we recognise. Keep the last good snapshot.
    case unrecognizedSchema(String)
}

/// Pure: `Data -> NormalizedUsage`. Rules (final-plan Step 1, proposal-C §4.3):
/// 1 lenient decode; 2 `limits[]` first; 3 legacy keys fill gaps; 4 alias table;
/// 5 empty = valid "no limits", unrecognisable = error, never a fabricated 0 %; 6 fixed order;
/// 7 `spend` preferred over legacy `extra_usage`, only when enabled.
public enum UsageNormalizer {
    static let legacySession = "five_hour"
    static let legacyWeekly = "seven_day"
    static let legacyScopedPrefix = "seven_day_"

    public static func normalize(_ data: Data) -> Result<NormalizedUsage, NormalizeError> {
        guard let root = JSONValue.parse(data) else {
            return .failure(.unrecognizedSchema("body is not JSON"))
        }
        guard let object = root.object else {
            return .failure(.unrecognizedSchema("top level is not an object"))
        }
        guard isRecognised(object) else {
            let keys = object.keys.sorted().prefix(8).joined(separator: ",")
            return .failure(.unrecognizedSchema("no known keys (\(keys))"))
        }
        var warnings: [String] = []
        var collected = fromLimits(object["limits"]?.array ?? [], warnings: &warnings)
        collected = fillFromLegacy(object, into: collected, warnings: &warnings)
        let spend = spendValue(object, warnings: &warnings)
        return .success(NormalizedUsage(windows: ordered(collected), spend: spend, warnings: warnings))
    }

    static func isRecognised(_ object: [String: JSONValue]) -> Bool {
        object.keys.contains { key in
            key == "limits" || key == legacySession || key == legacyWeekly
                || key.hasPrefix(legacyScopedPrefix) || key == "spend" || key == "extra_usage"
        }
    }

    /// Stable order; server order is kept inside the scoped and unknown groups.
    static func ordered(_ windows: [UsageWindow]) -> [UsageWindow] {
        windows.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.kind.sortRank != rhs.element.kind.sortRank {
                    return lhs.element.kind.sortRank < rhs.element.kind.sortRank
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    // MARK: limits[]

    static func fromLimits(_ entries: [JSONValue], warnings: inout [String]) -> [UsageWindow] {
        var result: [UsageWindow] = []
        for (index, entry) in entries.enumerated() {
            guard let window = window(fromLimit: entry, index: index, warnings: &warnings) else { continue }
            if result.contains(where: { $0.id == window.id }) {
                warnings.append("limits[\(index)]: duplicate \(window.id) ignored")
                continue
            }
            result.append(window)
        }
        return result
    }

    static func window(fromLimit entry: JSONValue, index: Int, warnings: inout [String]) -> UsageWindow? {
        guard let rawKind = entry["kind"]?.string?.lowercased(), !rawKind.isEmpty else {
            warnings.append("limits[\(index)]: missing kind")
            return nil
        }
        guard let percent = entry["percent"]?.double ?? entry["utilization"]?.double else {
            warnings.append("limits[\(index)]: missing percent")
            return nil
        }
        let model = entry["scope"]?["model"]
        let displayName = model?["display_name"]?.string
        guard let kind = kind(raw: rawKind, model: model, index: index, warnings: &warnings) else { return nil }
        return UsageWindow(
            kind: kind,
            group: entry["group"]?.string,
            label: label(kind: kind, displayName: displayName, entry: entry),
            usedPercent: NumberRange.percent(percent),
            resetsAt: LenientDate.parse(entry["resets_at"]),
            nominalDuration: duration(kind),
            severity: entry["severity"]?.string,
            isActive: entry["is_active"]?.bool
        )
    }

    static func kind(raw: String, model: JSONValue?, index: Int, warnings: inout [String]) -> WindowKind? {
        switch raw {
        case "session", "five_hour":
            return .session
        case "weekly_all", "weekly", "seven_day":
            return .weeklyAll
        case "weekly_scoped":
            let key = ModelAlias.key(id: model?["id"]?.string, displayName: model?["display_name"]?.string)
            guard let key else {
                warnings.append("limits[\(index)]: weekly_scoped without a model name")
                return nil
            }
            return .weeklyScoped(model: key)
        default:
            warnings.append("limits[\(index)]: unknown kind \(raw)")
            return .unknown(raw)
        }
    }

    static func label(kind: WindowKind, displayName: String?, entry: JSONValue) -> String {
        switch kind {
        case .session: return "Session"
        case .weeklyAll: return "Weekly"
        case .weeklyScoped(let key): return displayName ?? ModelAlias.displayLabel(forKey: key)
        case .unknown(let raw):
            if let name = displayName ?? entry["display_name"]?.string ?? entry["label"]?.string { return name }
            let words = raw.replacingOccurrences(of: "_", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    static func duration(_ kind: WindowKind) -> TimeInterval? {
        switch kind {
        case .session: return UsageWindow.sessionDuration
        case .weeklyAll, .weeklyScoped: return UsageWindow.weekDuration
        case .unknown: return nil
        }
    }

    // MARK: legacy keys (fill gaps only)

    /// Legacy models that had a `seven_day_<model>` key. Other `seven_day_*` keys
    /// (`breakdown`, `oauth_apps`, `cowork`, ...) are not per-model windows.
    static let legacyModelKeys: Set<String> = ["opus", "sonnet", "haiku", "fable", "design"]

    static func isLegacyModelKey(_ key: String) -> Bool {
        guard key.hasPrefix(legacyScopedPrefix) else { return false }
        return legacyModelKeys.contains(ModelAlias.canonical(String(key.dropFirst(legacyScopedPrefix.count))))
    }

    static func fillFromLegacy(
        _ object: [String: JSONValue], into existing: [UsageWindow], warnings: inout [String]
    ) -> [UsageWindow] {
        var result = existing
        let scopedKeys = object.keys.filter(isLegacyModelKey).sorted()
        let candidates: [(String, WindowKind)] =
            [(legacySession, .session), (legacyWeekly, .weeklyAll)]
            + scopedKeys.map { key in
                (key, .weeklyScoped(model: ModelAlias.canonical(String(key.dropFirst(legacyScopedPrefix.count)))))
            }
        for (key, kind) in candidates {
            guard let value = object[key], !value.isNull else { continue }
            guard !result.contains(where: { $0.id == kind.windowId }) else { continue }
            guard let percent = value["utilization"]?.double ?? value["percent"]?.double else {
                warnings.append("\(key): missing utilization")
                continue
            }
            let window = UsageWindow(
                kind: kind,
                group: kind == .session ? "session" : "weekly",
                label: label(kind: kind, displayName: nil, entry: value),
                usedPercent: NumberRange.percent(percent),
                resetsAt: LenientDate.parse(value["resets_at"]),
                nominalDuration: duration(kind)
            )
            result.append(window)
        }
        return result
    }

    // MARK: spend

    static func spendValue(_ object: [String: JSONValue], warnings: inout [String]) -> Spend? {
        if let spend = object["spend"], !spend.isNull {
            // The live API sends `enabled`; older fixtures send `is_enabled`. Either false means off.
            if spend["enabled"]?.bool == false || spend["is_enabled"]?.bool == false { return nil }
            if let value = modernSpend(spend) { return value }
            warnings.append("spend: unrecognised shape")
        }
        if let legacy = object["extra_usage"], !legacy.isNull {
            return legacySpend(legacy)
        }
        return nil
    }

    /// `spend: {enabled, used: {amount_minor, currency, exponent}, limit: {...}}`.
    static func modernSpend(_ spend: JSONValue) -> Spend? {
        guard let used = spend["used"], let usedMinor = used["amount_minor"]?.double else { return nil }
        let limit = spend["limit"]
        return Spend(
            usedMinor: NumberRange.minorUnits(usedMinor),
            limitMinor: limit?["amount_minor"]?.double.map(NumberRange.minorUnits),
            currency: used["currency"]?.string ?? limit?["currency"]?.string ?? "USD",
            exponent: NumberRange.exponent(used["exponent"]?.double ?? 2)
        )
    }

    /// Legacy `extra_usage: {is_enabled, used_credits, monthly_limit}` in cents. [LOW: CUT-derived]
    static func legacySpend(_ legacy: JSONValue) -> Spend? {
        guard legacy["is_enabled"]?.bool == true, let used = legacy["used_credits"]?.double else { return nil }
        return Spend(
            usedMinor: NumberRange.minorUnits(used),
            limitMinor: legacy["monthly_limit"]?.double.map(NumberRange.minorUnits),
            currency: legacy["currency"]?.string ?? "USD",
            exponent: 2
        )
    }
}
