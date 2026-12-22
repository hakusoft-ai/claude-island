import Foundation

/// Prepaid extra-usage credit, in minor units (cents) with an exponent, as the server reports it.
public struct CreditBalance: Hashable, Sendable, Codable {
    public let remainingMinor: Int
    public let grantedMinor: Int?     // sum of what the live tranches were granted; nil when unknown
    public let currency: String       // uppercased
    public let exponent: Int          // clamped 0...6
    /// The organization this balance belongs to (the balance is per organization, not per account).
    public let organizationId: String?

    public init(remainingMinor: Int, grantedMinor: Int?, currency: String, exponent: Int, organizationId: String? = nil) {
        self.organizationId = organizationId
        self.remainingMinor = max(0, remainingMinor)
        self.grantedMinor = grantedMinor
        self.currency = currency.uppercased()
        self.exponent = max(0, min(exponent, 6))
    }

    public var remaining: Decimal { Spend.major(remainingMinor, exponent) }
    public var granted: Decimal? { grantedMinor.map { Spend.major($0, exponent) } }

    /// remaining / granted, clamped to 0...1; nil without a positive grant.
    public var remainingFraction: Double? {
        guard let grantedMinor, grantedMinor > 0 else { return nil }
        return min(max(Double(remainingMinor) / Double(grantedMinor), 0), 1)
    }

    public var isEmpty: Bool { remainingMinor <= 0 }

    /// "$91.25"
    public func formattedRemaining(locale: Locale = .current) -> String {
        remaining.formatted(Decimal.FormatStyle.Currency(code: currency, locale: locale))
    }

    /// "$100.00", or nil when the grant is unknown.
    public func formattedGranted(locale: Locale = .current) -> String? {
        granted?.formatted(Decimal.FormatStyle.Currency(code: currency, locale: locale))
    }

    /// Any minor amount in this currency, e.g. a rate: "$8.40".
    public func format(minor: Double, locale: Locale = .current) -> String {
        let value = Decimal(minor.isFinite ? minor : 0) / pow(10, exponent)
        return value.formatted(Decimal.FormatStyle.Currency(code: currency, locale: locale))
    }
}
