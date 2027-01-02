import SwiftUI
import TrailKit

/// What stands on the map itself, without boxes: the compass and buttons in the upper right corner.
struct MapCorner: View {
    let map: MapModel
    /// Only the way back to the hiker is left on the map, where it always is.
    let isPutAway: Bool
    /// The map is with the hiker, and the compass changes what is up.
    var isOnTrail = false
    /// During a hike there can be room for one button only.
    var hasCompass = true
    /// Opens the rain map, on Find.
    var rain: (() -> Void)?
    /// Whether it can be chosen here what kind of map it is, and what of the map that may cover.
    var kindsRoom: CGSize?
    /// During a hike, when the sheet comes up.
    var kindsFade: FadesUnder?
    /// To the hiker, from anywhere on the map. It is always there.
    let locate: () -> Void
    /// The same as of the button for the kinds.
    var locateFades: FadesUnder?
    /// For the first time: there is no place yet to go to.
    var isLooking = false
    /// They are in the middle of the map already.
    let isWithMe: Bool
    /// Back to all of what a page is about, once a finger has moved the map away from it.
    var whole: (() -> Void)?
    /// Between the map and the list that does the same without it, while a route is drawn.
    var list: (() -> Void)?
    var showsList = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let space = 2.0

    private var turnsWithMe: Bool { MapModel.turnsWithMe.value && !map.isMoved }

    var body: some View {
        VStack(spacing: Self.space) {
            if hasCompass { canBePutAway(compass) }
            if let list {
                canBePutAway(
                    Button(action: list) { Image(systemName: showsList ? "map" : "list.bullet") }
                        .buttonStyle(OnMapCircle()).accessibilityLabel(showsList ? "Map" : "List"))
            }
            // Over what is below, for its card.
            if let kindsRoom { canBePutAway(kinds(kindsRoom)).zIndex(1) }
            if let locateFades { toMe.modifier(locateFades) } else { toMe }
            if let whole, !isPutAway {
                Button(action: whole) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(OnMapCircle()).accessibilityLabel("Show all of it")
                    .transition(.opacity)
            }
        }
    }

    /// Its place stays free, so that the button below doesn't move.
    @ViewBuilder private func canBePutAway(_ thing: some View) -> some View {
        if isPutAway {
            Color.clear.frame(width: OnMapCircle.touch, height: OnMapCircle.touch).allowsHitTesting(false)
        } else {
            thing.transition(.opacity)
        }
    }

    private var compass: some View {
        Button {
            if isOnTrail { map.turn() } else { map.turnNorth() }
        } label: {
            CompassFace(direction: map.direction)
        }
        .buttonStyle(OnMapCircle(hasGround: false))
        .accessibilityLabel("Compass")
        .accessibilityValue(
            isOnTrail && turnsWithMe ? "The way you walk is up" : map.direction == 0 ? "North is up" : "Turned"
        )
        .accessibilityHint(isOnTrail && !turnsWithMe ? "Turns the way you walk up" : "Turns north up")
    }

    /// Filled while the hiker is in the middle, as in Apple Maps.
    private var toMe: some View {
        Button(action: locate) {
            Image(systemName: isLooking ? "location.magnifyingglass" : isWithMe ? "location.fill" : "location")
        }
        .buttonStyle(OnMapCircle())
        .accessibilityLabel(isLooking ? "Finding you" : "Go to where you are")
        .accessibilityValue(isWithMe ? "In the middle" : "")
        .disabled(isLooking)
    }

    /// Opens the kinds of map next to it.
    @ViewBuilder private func kinds(_ room: CGSize) -> some View {
        let button = Button {
            map.isChoosing.toggle()
        } label: {
            Image(systemName: "square.3.layers.3d")
        }
        .buttonStyle(OnMapCircle(isOn: map.isChoosing))
        .accessibilityLabel(rain == nil ? "Kind of map" : "Kind of map, and rain")
        .accessibilityValue(MapKind.choice.value.name)
        .accessibilityIdentifier("map-kind")
        .overlay(alignment: .topTrailing) {
            ZStack(alignment: .topTrailing) {
                if map.isChoosing {
                    MapKindCard(map: map, room: room, rain: rain)
                        .transition(
                            reduceMotion
                                ? .opacity : .scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.25), value: map.isChoosing)
            .frame(width: min(room.width, 292), alignment: .topTrailing)
            .offset(x: -52)
        }
        if let kindsFade { button.modifier(kindsFade) } else { button }
    }
}

/// A see-through circle of 40 points on a target of 48.
struct OnMapCircle: ButtonStyle {
    /// How much of it can be touched, more than is seen.
    static let touch = 48.0
    var hasGround = true
    /// What it opens is there.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold)).foregroundStyle(isOn ? Color.onLake : .lake)
            .frame(width: 40, height: 40)
            .background {
                if isOn {
                    Circle().fill(.lake)
                } else if hasGround {
                    Circle().fill(.ultraThinMaterial).overlay { Circle().fill(Color.paper.opacity(0.5)) }
                        .overlay { Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5) }
                }
            }
            .frame(width: Self.touch, height: Self.touch)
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

/// Over the sheet: the scale on the left, and whose map it is on the right.
struct UnderMap: View {
    let map: MapModel
    let pace: PersonalPace
    /// Without its scale, while everything else is put away.
    var hasScale = true
    let credit: () -> Void

    var body: some View {
        HStack(alignment: .bottom) {
            if hasScale, let scale = MapScale(metresPerPoint: map.metres, pace: pace) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(scale.text).font(.custom("NationalPark-Bold", size: 13, relativeTo: .footnote))
                        .foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.7).onLand()
                    ScaleLine().stroke(Color(uiColor: MapLook.land), style: .init(lineWidth: 5.5, lineCap: .round))
                        .overlay { ScaleLine().stroke(.ink, style: .init(lineWidth: 2.25, lineCap: .round)) }
                        .frame(width: scale.width, height: 8)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .modifier(KeepsNamesAway(map: map, print: .scale))
                .layoutPriority(1)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Scale: \(scale.spoken)")
                .accessibilityIdentifier("scale")
            }
            Spacer(minLength: 8)
            Button(action: credit) {
                Text("© OpenStreetMap").font(.system(size: 11)).foregroundStyle(.soft).onLand()
                    .modifier(KeepsNamesAway(map: map, print: .credit))
                    .frame(minHeight: 44, alignment: .bottom).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("© OpenStreetMap contributors. More about the map")
        }
        .padding(.horizontal, 16)
    }
}

/// Tells the map where this stands, so that no name lies under it.
private struct KeepsNamesAway: ViewModifier {
    let map: MapModel
    let print: MapModel.SmallPrint

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            map.smallPrint[print] = $0
        }
        .onDisappear { map.smallPrint[print] = nil }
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
