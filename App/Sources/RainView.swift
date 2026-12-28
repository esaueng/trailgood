import SwiftUI
import TrailKit

/// A place that the rain map is about, such as where a trail starts.
struct RainSpot: Hashable {
    let name: String
    let place: Coordinate
}

/// The rain map: what the radar saw last and the next hours, on the one map, with the time on the sheet under it.
struct RainView: View {
    /// Nil for where the hiker is.
    let spot: RainSpot?
    /// What Find shows of the map.
    let sight: MapSight?

    var body: some View { RainPage(spot: spot, view: Self.view(spot, sight)) }

    /// Rain is seen from farther out than a trail: half as wide, m.
    private static let reach = 120_000.0

    /// What is in the middle, and how much is around it.
    private static func view(_ spot: RainSpot?, _ sight: MapSight?) -> (middle: Coordinate, area: MapArea?) {
        // The middle of Michigan, for the moment before the map has come to rest.
        let middle = spot?.place ?? sight?.view.middle ?? Coordinate(latitude: 44.8, longitude: -85.6)
        // Who looks at more of the state already goes on doing so.
        let reach = max(reach, spot == nil ? sight.map { $0.view.metres * $0.size.width / 2 } ?? 0 : 0)
        let (north, east) = (reach / 111_195, reach / 111_195 / cos(middle.latitude * .pi / 180))
        let corners = [-1.0, 1].map {
            Coordinate(latitude: middle.latitude + $0 * north, longitude: middle.longitude + $0 * east)
        }
        return (middle, MapArea(around: corners))
    }
}

private struct RainPage: View {
    private struct Wish: Equatable {
        var step: RainStep?
        var made: Date?
        var isDark: Bool
    }

    /// How long each step is shown, s.
    private static let pace = 1.1

    let spot: RainSpot?
    /// As it was when the page opened, or the map would move by itself.
    @State private var view: (middle: Coordinate, area: MapArea?)
    @State private var now = Date.now
    @State private var chosen: RainMap.Frame?
    @State private var picture: RainPicture?
    @State private var isPlaying = false
    /// The hiker has taken over.
    @State private var isTouched = false
    @Environment(AppModel.self) private var model
    @Environment(\.isOpen) private var isOpen
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    init(spot: RainSpot?, view: (middle: Coordinate, area: MapArea?)) {
        self.spot = spot
        _view = State(initialValue: view)
    }

    private var forecasts: Forecasts { model.forecasts }

    var body: some View {
        let steps = forecasts.rainSteps(at: now)
        let index = index(in: steps)
        SheetPage {
            if steps.isEmpty { nothing } else { said(steps, index) }
        } content: {
            if !steps.isEmpty { explanation(steps) }
        } buttons: {
            if steps.isEmpty {
                LookForWeather().frame(maxWidth: .infinity, alignment: .leading)
            } else {
                controls(steps, index)
            }
        }
        .onMap(MapScene(spot: mark, rain: picture, label: label(steps)), view.area.map(MapCamera.around) ?? .free)
        .task(id: Wish(step: steps.isEmpty ? nil : steps[index], made: forecasts.weather?.rain?.made, isDark: isDark)) {
            await show(steps, index)
        }
        .task(id: isPlaying) { if isPlaying { await play() } }
        .task { await begin() }
        .task(id: isOpen) {
            while isOpen, !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: isOpen) { if !isOpen { isPlaying = false } }
    }

    private var isDark: Bool { colorScheme == .dark }

    // MARK: Which step

    /// The one that was chosen, or the nearest to it when newer weather has other ones.
    private func index(in steps: [RainStep]) -> Int {
        guard let chosen else { return 0 }
        return steps.firstIndex { $0.frame == chosen }
            ?? steps.indices.min {
                abs(steps[$0].frame.time.timeIntervalSince(chosen.time))
                    < abs(steps[$1].frame.time.timeIntervalSince(chosen.time))
            } ?? 0
    }

    private func show(_ steps: [RainStep], _ index: Int) async {
        guard steps.indices.contains(index) else { return picture = nil }
        let new = await forecasts.picture(of: steps[index], isDark: isDark)
        if Task.isCancelled { return }
        picture = new
        // So that the next one is there at once.
        if index + 1 < steps.count { _ = await forecasts.picture(of: steps[index + 1], isDark: isDark) }
    }

    /// Plays once by itself, after the hiker has seen how it is now. Not for whoever wants no motion or has it read
    /// out, nor with text so large that the words take more or less room each time.
    private func begin() async {
        guard !reduceMotion, !textSize.isAccessibilitySize, !hasVoiceOver, !hasSwitchControl else { return }
        try? await Task.sleep(for: .seconds(1.8))
        if !Task.isCancelled, !isTouched, isOpen { isPlaying = true }
    }

    /// To the last step, and stays there.
    private func play() async {
        var steps = forecasts.rainSteps()
        if index(in: steps) == steps.count - 1 { chosen = steps.first?.frame }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.pace))
            if Task.isCancelled { return }
            steps = forecasts.rainSteps()
            let next = index(in: steps) + 1
            guard steps.indices.contains(next) else { break }
            chosen = steps[next].frame
        }
        isPlaying = false
    }

    // MARK: What it says

    /// Where the hiker is, while the rain map has that.
    private var here: Coordinate? {
        guard spot == nil, let place = model.whereabouts.place, let area = forecasts.weather?.rain?.area,
            area.south...area.north ~= place.latitude, area.west...area.east ~= place.longitude
        else { return nil }
        return place
    }

    /// The place that the words are about, when the map doesn't show it as the hiker.
    private var mark: Coordinate? { spot?.place ?? (here == nil && picture != nil ? view.middle : nil) }

    private var words: String? {
        guard let picture else { return nil }
        if let spot { return picture.words(at: spot.place, "at \(spot.name)") }
        return here.map { picture.words(at: $0) } ?? picture.words(at: view.middle, "at the ring on the map")
    }

    private func label(_ steps: [RainStep]) -> String {
        guard let picture, let words else { return "Rain map" }
        return "Rain map, \(picture.step.title). \(words)"
    }

    /// The words and the time are always of the same picture. The title can have changed since, at midnight.
    private func title(_ steps: [RainStep], _ index: Int) -> String {
        steps.first { $0.frame == picture?.step.frame }?.title ?? steps[index].title
    }

    private func said(_ steps: [RainStep], _ index: Int) -> some View {
        let title = title(steps, index)
        let isCalm = reduceMotion || textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: title, text: words ?? "Getting the rain map")
                .contentTransition(isCalm ? .identity : .numericText())
                .animation(isCalm ? nil : .easeOut(duration: 0.25), value: title)
                .accessibilityIdentifier("rain-title")
            RainLegend().padding(.top, 10)
            from(steps[index]).padding(.top, 8).padding(.bottom, 12)
        }
    }

    /// On the edge of the screen, so that they stay under the finger when the words over them take more room.
    private func controls(_ steps: [RainStep], _ index: Int) -> some View {
        let title = title(steps, index)
        return HStack(spacing: 14) {
            Button {
                (isTouched, isPlaying) = (true, !isPlaying)
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.onLake).frame(width: 58, height: 58).background(.lake, in: .circle)
            }
            .buttonStyle(WordsButton())
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            if steps.count > 1 {
                Slider(
                    value: Binding { Double(index) } set: {
                        (isTouched, isPlaying) = (true, false)
                        chosen = steps[min(max(Int($0.rounded()), 0), steps.count - 1)].frame
                    }, in: 0...Double(steps.count - 1), step: 1
                )
                .tint(.lake)
                .accessibilityLabel("Time")
                .accessibilityValue([title, words].compactMap(\.self).joined(separator: ". "))
                .accessibilityIdentifier("rain-time")
            }
        }
    }

    /// From when it is, and whose. What the radar saw has its time in the words.
    @ViewBuilder private func from(_ step: RainStep) -> some View {
        if let from = forecasts.rainForecast(at: now) {
            if from.isOld {
                VStack(alignment: .leading, spacing: 6) {
                    ForecastFrom(from: from)
                    Text(WeatherReport.credit).font(.subheadline).foregroundStyle(.soft)
                }
            } else {
                Text("\(step.isRadar ? "" : "\(from.text). ")\(WeatherReport.credit).")
                    .font(.subheadline).foregroundStyle(.soft)
            }
        }
    }

    private func explanation(_ steps: [RainStep]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PageBlock("What it shows") {
                if let radar = steps.first(where: \.isRadar) {
                    Text(
                        "First what the radar saw at \(Units.clock(radar.frame.time.timeIntervalSince1970)), and then a forecast for each hour."
                    )
                    .foregroundStyle(.ink)
                } else {
                    Text("A forecast for each hour. There’s no new picture from the radar.").foregroundStyle(.ink)
                }
                Text("Gray is where no radar reaches, so nobody knows there.").foregroundStyle(.ink)
                Text(
                    "It is on this iPhone for all of Michigan, so it works without a signal, and nobody learns which place you look at."
                )
                .foregroundStyle(.ink)
                LookForWeather()
            }
        }
        .padding(.top, 14)
    }

    /// Why there is no map.
    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle(title: "Rain map")
            if forecasts.isOnItsWay {
                Text("Getting the weather").foregroundStyle(.ink)
            } else if let from = forecasts.rainForecast(at: now) {
                Text("The hours of the rain map on this iPhone are over.").foregroundStyle(.ink)
                ForecastFrom(from: from)
            } else {
                Text("No rain map on this iPhone yet. TrailGood gets it when you open it with a connection.")
                    .foregroundStyle(.ink)
            }
        }
        .padding(.bottom, 12)
    }
}

/// What the colors mean. On the ground of the map, as there the land shines through them.
private struct RainLegend: View {
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .subheadline) private var size = 14.0

    var body: some View {
        Flow(spacing: 12) {
            kind("Rain", [.lightRain, .moderateRain, .heavyRain])
            kind("Rain or snow", [.lightMix, .moderateMix, .heavyMix])
            kind("Snow", [.lightSnow, .moderateSnow, .heavySnow])
        }
        .font(.subheadline).foregroundStyle(.soft)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Colors: rain is violet, rain or snow is copper, and snow is blue. More is \(colorScheme == .dark ? "brighter" : "darker")."
        )
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("rain-legend")
    }

    private func kind(_ name: String, _ steps: [RainMap.Step]) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(steps, id: \.self) { step in
                    let color = RainPicture.color(of: step, isDark: colorScheme == .dark)
                    Color(
                        red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255
                    )
                    .opacity(Double(color.alpha) / 255).frame(width: size, height: size)
                }
            }
            .background(Color(uiColor: MapLook.land)).clipShape(.rect(cornerRadius: 4))
            Text(name)
        }
    }
}
