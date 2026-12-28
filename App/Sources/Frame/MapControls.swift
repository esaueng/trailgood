import SwiftUI
import TrailKit

/// What stands on the map itself, without boxes: the compass and buttons in the upper right corner.
struct MapCorner: View {
    let map: MapModel
    /// The place for the rain map, on Find. Nothing is there until there is weather.
    var rain: (() -> Void)?
    let locate: () -> Void
    var isLooking = false
    /// The hiker isn't on the map, or nobody has asked yet where they are.
    let asksWhere: Bool
    /// Back to all of what a page is about, once a finger has moved the map away from it.
    var whole: (() -> Void)?

    var body: some View {
        VStack(spacing: 2) {
            Button { map.turnNorth() } label: { CompassFace(direction: map.direction) }
                .buttonStyle(OnMapCircle(hasGround: false))
                .accessibilityLabel("Compass")
                .accessibilityValue(map.direction == 0 ? "North is up" : "Turned")
                .accessibilityHint("Turns north up")
            if let rain {
                Button(action: rain) { Image(systemName: "cloud.rain") }.buttonStyle(OnMapCircle())
                    .accessibilityLabel("Rain map")
            }
            if asksWhere {
                Button(action: locate) { Image(systemName: isLooking ? "location.fill" : "location") }
                    .buttonStyle(OnMapCircle())
                    .accessibilityLabel(isLooking ? "Finding you" : "Go to where you are")
                    .disabled(isLooking)
                    .transition(.opacity)
            }
            if let whole {
                Button(action: whole) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(OnMapCircle()).accessibilityLabel("Show all of it")
                    .transition(.opacity)
            }
        }
    }
}

/// A see-through circle of 40 points on a target of 48.
struct OnMapCircle: ButtonStyle {
    var hasGround = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold)).foregroundStyle(.lake)
            .frame(width: 40, height: 40)
            .background {
                if hasGround {
                    Circle().fill(.ultraThinMaterial).overlay { Circle().fill(Color.paper.opacity(0.5)) }
                        .overlay { Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5) }
                }
            }
            .frame(width: 48, height: 48)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct CompassFace: View {
    let direction: Double

    var body: some View {
        ZStack {
            needle.rotationEffect(.degrees(-direction))
            Text("N").font(.custom("NationalPark-ExtraBold", fixedSize: 12)).foregroundStyle(.ink)
                .frame(width: 17, height: 17).background(.paper, in: .circle)
        }
        .frame(width: 40, height: 40)
    }

    private var needle: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            for (side, color) in [(-1.0, Color.stop), (1.0, .soft)] {
                var tip = Path()
                tip.move(to: CGPoint(x: middle.x, y: middle.y + side * 18))
                tip.addLine(to: CGPoint(x: middle.x - 5, y: middle.y + side * 7))
                tip.addLine(to: CGPoint(x: middle.x + 5, y: middle.y + side * 7))
                tip.closeSubpath()
                context.stroke(tip, with: .color(.paper), style: StrokeStyle(lineWidth: 3.5, lineJoin: .round))
                context.fill(tip, with: .color(color))
            }
        }
    }
}

/// A round length on the map, and how long this hiker needs for it.
struct MapScale: Equatable {
    /// Points.
    let width: Double
    let text: String

    /// - Parameter metres: For each point of the map.
    init?(metres: Double, longest: Double = 140, pace: PersonalPace) {
        guard metres > 0 else { return nil }
        let lengths = Units.scale
        guard let length = lengths.last(where: { $0.metres / metres <= longest }) ?? lengths.first else { return nil }
        width = (length.metres / metres * 2).rounded() / 2
        let isWalk = Units.walkable.contains(length.metres)
        let time = isWalk ? pace.forecast(for: length.metres, climb: nil)?.walking : nil
        text = [length.name, time.map { "about \(Units.duration(hours: $0 / 3600))" }].compactMap(\.self)
            .joined(separator: ", ")
    }
}

/// Over the sheet: the scale on the left, and whose map it is on the right.
struct UnderMap: View {
    let map: MapModel
    let pace: PersonalPace
    /// Without its scale, while everything else is put away.
    var hasScale = true
    let credit: () -> Void

    var body: some View {
        HStack(alignment: .bottom) {
            if hasScale, let scale = MapScale(metres: map.metres, pace: pace) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(scale.text).font(.custom("NationalPark-Bold", size: 13, relativeTo: .footnote))
                        .foregroundStyle(.ink).onLand()
                    ScaleLine().stroke(Color(uiColor: MapLook.land), style: .init(lineWidth: 5.5, lineCap: .round))
                        .overlay { ScaleLine().stroke(.ink, style: .init(lineWidth: 2.25, lineCap: .round)) }
                        .frame(width: scale.width, height: 8)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Scale: \(scale.text)")
                .accessibilityIdentifier("scale")
            }
            Spacer(minLength: 8)
            Button(action: credit) {
                Text("© OpenStreetMap").font(.system(size: 11)).foregroundStyle(.soft).onLand()
                    .frame(minHeight: 44, alignment: .bottom).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("© OpenStreetMap contributors. More about the map")
        }
        .padding(.horizontal, 16)
    }
}

private struct ScaleLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.move(to: CGPoint(x: rect.midX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

extension View {
    /// A thin edge in the color of the land, as the names on the map have, so that words need no box there.
    func onLand() -> some View {
        let land = Color(uiColor: MapLook.land)
        return shadow(color: land, radius: 0.6).shadow(color: land, radius: 0.6).shadow(color: land, radius: 0.6)
            .shadow(color: land, radius: 1)
    }
}
