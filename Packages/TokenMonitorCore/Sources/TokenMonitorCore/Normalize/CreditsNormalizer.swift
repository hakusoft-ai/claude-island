import Foundation

/// Pure: the `prepaid/credits` 200 body -> `CreditBalance`. Lenient: only the remaining amount is
/// required, everything else falls back (exponent 2, USD) or is left out (granted).
public enum CreditsNormalizer {
    public static func parse(_ data: Data, organizationId: String? = nil) -> CreditBalance? {
        guard let root = JSONValue.parse(data), root.object != nil else { return nil }
        let credits = root["balance"]?["credits"]
        guard let remaining = credits?["amount_minor"]?.double ?? root["amount"]?.double else { return nil }
        let remainingMinor = NumberRange.minorUnits(remaining)
        let exponent = credits?["exponent"]?.double.map(NumberRange.exponent) ?? 2
        let currency = root["currency"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "USD"
        return CreditBalance(
            remainingMinor: remainingMinor, grantedMinor: granted(root, atLeast: remainingMinor),
            currency: currency, exponent: exponent, organizationId: organizationId
        )
    }

    /// Sum over live and promo tranches; a sum below what is left means the grant is not trustworthy.
    private static func granted(_ root: JSONValue, atLeast remaining: Int) -> Int? {
        let tranches = (root["tranches"]?.array ?? []) + (root["promo_tranches"]?.array ?? [])
        let grants = tranches.compactMap { $0["granted_amount_minor_units"]?.double }
        guard !grants.isEmpty else { return nil }
        let sum = grants.reduce(0) { $0 + NumberRange.minorUnits($1) }
        return sum >= remaining ? sum : nil
    }
}
