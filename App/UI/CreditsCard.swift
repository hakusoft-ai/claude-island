import SwiftUI
import TokenMonitorCore
import TokenMonitorServices

/// Prepaid extra-usage credit in the popover (mockup extra-credits.html, sections 3 and 4): what is left, a bar of
/// the grant, and one sentence on when it runs out. Shown whenever a balance is held, also while it is not in use.
struct CreditsCard: View {
    let status: CreditsStatus
    let now: Date
    var format = UsageFormat()

    private var colour: Color {
        switch status.state {
        case .usedUp, .capped: return Theme.crit
        case .paying: return status.isLow(now: now) ? Theme.warn : Theme.credit
        case .idle: return Theme.credit
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Credits").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("Extra usage").font(Theme.caption).foregroundStyle(Theme.ink3)
                Spacer(minLength: 4)
                Text(status.cardTag).font(Theme.caption).foregroundStyle(Theme.ink3)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(status.amount).font(Theme.mono(24)).tracking(-1.4)
                    .foregroundStyle(status.state == .idle || colour == Theme.credit ? Theme.ink : colour)
                if let granted = status.balance.formattedGranted() {
                    Text("left of \(granted)").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                } else {
                    Text("left").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
            }
            .padding(.top, 4).padding(.bottom, 2)
            MeterTrack(fraction: status.fraction, colour: colour, height: 7).padding(.vertical, 6)
            sentence
            if status.state == .paying, status.used != nil || status.hourlyRate != nil {
                HStack(spacing: 16) {
                    if let used = status.used { figure(used, "used") }
                    if status.rateIsTiny {
                        (Text("under ") + Text(status.smallestAmount).fontWeight(.semibold).foregroundStyle(Theme.ink2) + Text(" an hour"))
                    } else if let rate = status.hourlyRate {
                        (Text("about ") + Text(rate).fontWeight(.semibold).foregroundStyle(Theme.ink2) + Text(" an hour"))
                    }
                }
                .font(Theme.caption).foregroundStyle(Theme.ink3).padding(.top, 5)
            }
        }
        .padding(.bottom, 3)
        .cardChrome()
        .accessibilityElement(children: .combine)
    }

    private var sentence: some View {
        let parts = status.cardSentence(now: now, format: format)
        return (Text(parts.bold).fontWeight(.semibold).foregroundStyle(Theme.ink) + Text(parts.rest))
            .font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func figure(_ value: String, _ label: String) -> Text {
        Text(value).fontWeight(.semibold).foregroundStyle(Theme.ink2) + Text(" \(label)")
    }
}
