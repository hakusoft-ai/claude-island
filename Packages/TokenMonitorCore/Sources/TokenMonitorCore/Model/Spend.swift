import Foundation

/// Extra-usage credit, in minor units (cents) with an exponent, as the server reports it.
public struct Spend: Hashable, Sendable, Codable {
    public let usedMinor: Int
    public let limitMinor: Int?
    public let currency: String
    public let exponent: Int

    public init(usedMinor: Int, limitMinor: Int?, currency: String, exponent: Int) {
        self.usedMinor = usedMinor
        self.limitMinor = limitMinor
        self.currency = currency.uppercased()
        self.exponent = max(0, min(exponent, 6))
    }

    public var used: Decimal { Self.major(usedMinor, exponent) }
    public var limit: Decimal? { limitMinor.map { Self.major($0, exponent) } }

    public var usedFraction: Double? {
        guard let limitMinor, limitMinor > 0 else { return nil }
        return Double(usedMinor) / Double(limitMinor)
    }

    /// "$12.40 of $50.00", or "$12.40" without a limit.
    public func formatted(locale: Locale = .current) -> String {
        let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
        let usedText = used.formatted(style)
        guard let limit else { return usedText }
        return "\(usedText) of \(limit.formatted(style))"
    }

    /// Shared with `CreditBalance`.
    static func major(_ minor: Int, _ exponent: Int) -> Decimal {
        var value = Decimal(minor)
        for _ in 0..<exponent { value /= 10 }
        return value
    }
}
