import SwiftUI
import TrailKit

/// One line on Find, between how many trails there are and the list: "41°, rain from about 3 PM", for the middle of the map.
/// Opens the rain map.
struct WeatherLine: View {
    /// What can be seen of the map.
    let sight: MapSight?
    /// Where the first trail in the list is, the nearest to the middle. Of all of Michigan the middle is out on the lake,
    /// where there is no forecast.
    let first: Coordinate?
    @Environment(AppModel.self) private var model
    @State private var middle: WeatherReport?
    @State private var trail: WeatherReport?

    private var isOnLake: Bool { middle.map { $0.hasWeather && $0.line == nil } ?? false }

    var body: some View {
        let isOfTrail = isOnLake && trail?.line != nil
        let report = isOfTrail ? trail : middle
        VStack(alignment: .leading, spacing: 2) {
            if let line = report?.line {
                Button { model.frame.open(.rain(nil), at: .low) } label: {
                    LinkRow(text: line, symbol: report?.symbol)
                }
                .buttonStyle(WordsButton())
                .accessibilityLabel(
                    "\(Units.spoken(line)), \(isOfTrail ? "at the first trail in the list" : "in the middle of this map")"
                )
                .accessibilityHint("Opens the rain map")
                .accessibilityIdentifier("weather-line")
                if let from = report?.from {
                    ForecastFrom(from: from, more: isOfTrail ? ", at the first trail here" : ", for the middle of this map")
                }
            } else if let nothing = report?.nothing, !model.forecasts.isOnItsWay {
                Text(nothing).foregroundStyle(.soft)
            } else {
                Text("Getting the weather").foregroundStyle(.soft)
            }
        }
        .padding(.bottom, 4)
        .reports(on: sight?.view.middle, into: $middle)
        .reports(on: isOnLake ? first : nil, into: $trail)
    }
}

/// On a trail's page, between elevation and daylight: official alerts, the time the hike would take from now, the hours.
struct TrailWeather: View {
    let hike: Hike
    /// How long the walk takes this hiker, s. Nil when nobody knows.
    let time: Double?
    @Environment(AppModel.self) private var model
    @State private var report: WeatherReport?

    var body: some View {
        PageBlock(title: "Weather") {
            if let from = report?.from, !from.isOld { Text(from.text).font(.subheadline).foregroundStyle(.soft) }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let report {
                    ForEach(report.alerts ?? []) { AlertBlock(alert: $0, now: report.now) }
                    if let notice = report.alertsNotice { Text(notice).foregroundStyle(.soft) }
                    if let from = report.from, from.isOld { ForecastFrom(from: from) }
                    forecast(report)
                    if report.nothing != nil || report.from?.isOld == true || report.alertsNotice != nil {
                        LookForWeather()
                    }
                } else {
                    Text("Getting the weather").foregroundStyle(.soft)
                }
            }
        }
        .reports(on: hike.start ?? hike.mark, hike: time, into: $report)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trail-weather")
    }

    @ViewBuilder private func forecast(_ report: WeatherReport) -> some View {
        if let line = report.line {
            Text("\(line).").foregroundStyle(.ink)
                .accessibilityIdentifier("trail-weather-line")
            if let limit = report.limit { Text(limit).foregroundStyle(.ink) }
            HourStrip(hours: report.hours)
            Text(
                (report.isForHike ? "Shaded is your hike, if you start now. " : "") + "\(WeatherReport.credit)."
            )
            .font(.subheadline).foregroundStyle(.soft)
            Button {
                let spot = (hike.start ?? hike.mark).map { RainSpot(name: hike.name, place: $0) }
                model.frame.open(.rain(spot), at: .low)
            } label: { LinkRow(text: "Rain map") }
            .buttonStyle(WordsButton())
        } else if let nothing = report.nothing {
            Text(model.forecasts.isOnItsWay ? "Getting the weather" : nothing).foregroundStyle(.ink)
        }
    }
}

/// What the hiker has to know before setting out, right under what is closed: it gets dark before they are back, or an
/// official alert is out for the time of the hike.
struct HikeCautions: View {
    let hike: Hike
    let time: TimeForecast?
    @State private var report: WeatherReport?

    var body: some View {
        // Never empty, or nothing would look for the alerts.
        VStack(spacing: 0) {
            ForEach(report?.alerts ?? []) { alert in
                CareBlock(
                    title: alert.event, text: "\(alert.when(at: report?.now ?? .now)). All of it is under “Weather”."
                )
                .padding(.bottom, 10)
            }
            if let place = hike.start ?? hike.mark, hike.access.status != .closed {
                TimelineView(.everyMinute) { now in
                    if let text = DaylightText(at: place, now: now.date, time: time?.time), let warning = text.warning {
                        CareBlock(title: "Dark before you’re back", text: "\(text.text) \(warning)")
                            .padding(.bottom, 10)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .reports(on: hike.start ?? hike.mark, hike: time?.time, into: $report)
    }
}

// MARK: Its parts

/// On Care ground, like what is closed.
struct CareBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                MarkSign(mark: "!", color: .care)
                Text(title).font(.heading).foregroundStyle(.care)
            }
            Text(text).foregroundStyle(.ink)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.careGround, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("caution")
    }
}

/// An official alert, word for word. A long one shows its beginning, and all of it after a tap.
private struct AlertBlock: View {
    let alert: WeatherAlert
    let now: Date
    @State private var isOpen = false
    @Environment(\.dynamicTypeSize) private var textSize

    private var words: String { [alert.text, alert.advice].compactMap(\.self).joined(separator: "\n\n") }
    /// Longer than about six lines.
    private var isLong: Bool { words.count > 260 && !textSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    MarkSign(mark: "!", color: .care)
                    Text(alert.event).font(.heading).foregroundStyle(.care)
                }
                Text("\(alert.when(at: now)). \(alert.said).").fontWeight(.semibold)
                if let notice = alert.placeNotice { Text(notice) }
                // Folded without its empty lines, or one of them could be the last to be seen, and it would look whole.
                Text(isLong && !isOpen ? words.replacing(/\n\s*\n/, with: "\n") : words)
                    .lineLimit(isLong && !isOpen ? 6 : nil).accessibilityLabel(words)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("alert")
            if isLong {
                Button(isOpen ? "Show less" : "Read all of it") { isOpen.toggle() }
                    .buttonStyle(WordsButton()).font(.heading).foregroundStyle(.care).frame(minHeight: 44)
                    // VoiceOver has read all of it already.
                    .accessibilityHidden(true)
            }
        }
        .font(.callout).foregroundStyle(.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.careGround, in: .rect(cornerRadius: 14))
    }
}

/// The hours next to each other. Those of the hike stand on Mist.
private struct HourStrip: View {
    let hours: [WeatherReport.Hour]
    @Environment(\.isOpen) private var isOpen
    @ScaledMetric(relativeTo: .subheadline) private var width = 54

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                    let isFirst = index == 0 || !hours[index - 1].isDuringHike
                    let isLast = index == hours.count - 1 || !hours[index + 1].isDuringHike
                    VStack(spacing: 5) {
                        Text(hour.title).foregroundStyle(.ink)
                        WeatherSign(symbol: hour.symbol, size: 22).frame(minHeight: 28)
                        Text(hour.temperature).font(.custom("NationalPark-ExtraBold", size: 17, relativeTo: .body))
                            .foregroundStyle(.ink)
                        if hasChance {
                            Text(hour.chance ?? " ").fontWeight(.bold).foregroundStyle(.rain)
                        }
                    }
                    .font(.subheadline).lineLimit(1).fixedSize()
                    .frame(minWidth: width, maxHeight: .infinity, alignment: .top)
                    .padding(.vertical, 8).padding(.horizontal, 2)
                    .background {
                        if hour.isDuringHike {
                            UnevenRoundedRectangle(
                                topLeadingRadius: isFirst ? 14 : 0, bottomLeadingRadius: isFirst ? 14 : 0,
                                bottomTrailingRadius: isLast ? 14 : 0, topTrailingRadius: isLast ? 14 : 0
                            )
                            .fill(.mist)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hour.spoken)
                    .accessibilityAddTraits(.isStaticText)
                }
            }
            // As high as the highest of them, so that what is shaded has a straight edge.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .accessibilityHidden(!isOpen)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -18)
        .accessibilityIdentifier("hours")
    }

    private var hasChance: Bool { hours.contains { $0.chance != nil } }
}

/// A sun, cloud or drops, in the colors of the thing. The words next to it say the same.
private struct WeatherSign: View {
    let symbol: String
    let size: Double
    @ScaledMetric private var scale = 1.0

    var body: some View {
        let cloud = Color.soft.opacity(0.75)
        let sky = Color(uiColor: .of(Shade(0xC97F08, 0xFFD27A)))
        let isSky = symbol.hasPrefix("sun") || symbol.hasPrefix("moon")
        let hasSky = symbol.hasPrefix("cloud.sun") || symbol.hasPrefix("cloud.moon")
        Image(systemName: "\(symbol).fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(isSky ? sky : cloud, hasSky || isSky ? sky : .rain, .rain)
            .font(.system(size: size * scale))
            .accessibilityHidden(true)
    }
}

/// Words that lead to another page.
private struct LinkRow: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { WeatherSign(symbol: symbol, size: 18) }
            Text(text).font(.custom("NationalPark-Bold", size: 18, relativeTo: .headline)).foregroundStyle(.lake)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").fontWeight(.bold).foregroundStyle(.lake).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
    }
}

/// "Forecast from 10 AM". An old one is on Care ground.
struct ForecastFrom: View {
    let from: WeatherReport.From
    var more = ""

    var body: some View {
        if from.isOld {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                MarkSign(mark: "!", color: .care)
                Text(from.text + more).fontWeight(.semibold).foregroundStyle(.ink)
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.careGround, in: .rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        } else {
            Text(from.text + more).font(.subheadline).foregroundStyle(.soft)
        }
    }
}

/// Looks for newer weather now, and says what came of it.
struct LookForWeather: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let look = model.forecasts.look
        VStack(alignment: .leading, spacing: 8) {
            switch look {
            case .failed(let reason): Text(reason).fontWeight(.semibold).foregroundStyle(.ink)
            case .isNewest: Text("This is the newest there is.").foregroundStyle(.ink)
            case .idle, .looking, .waitsForHike: EmptyView()
            }
            Button(look == .looking ? "Looking" : "Look for newer weather") {
                Task { await model.forecasts.look(asked: true) }
            }
            .buttonStyle(ChipButton()).disabled(look == .looking)
        }
    }
}

extension Forecasts {
    /// There is none yet, and nobody knows whether there will be.
    var isOnItsWay: Bool { weather == nil && (!hasOpened || look == .looking) }
}

// MARK: When it is made

extension View {
    /// Keeps the report on a place up to date while the screen is open: with every minute, and when newer weather has come.
    fileprivate func reports(
        on place: Coordinate?, hike: TimeInterval? = nil, into report: Binding<WeatherReport?>
    ) -> some View {
        modifier(Reports(place: place, hike: hike, report: report))
    }
}

private struct Reports: ViewModifier {
    private struct Wish: Equatable {
        var place: Coordinate
        var hike: TimeInterval?
        var weather: Date?
        var hasOpened: Bool
    }

    let place: Coordinate?
    let hike: TimeInterval?
    @Binding var report: WeatherReport?
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen

    func body(content: Content) -> some View {
        content.task(id: wish) {
            guard let wish, wish.hasOpened else { return }
            while !Task.isCancelled {
                let new = await model.forecasts.report(at: wish.place, hike: wish.hike)
                if Task.isCancelled { return }
                report = new
                let second = Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(60 - second))
            }
        }
    }

    private var wish: Wish? {
        guard isOpen, let place else { return nil }
        return Wish(
            place: place, hike: hike, weather: model.forecasts.weather?.published, hasOpened: model.forecasts.hasOpened)
    }
}
