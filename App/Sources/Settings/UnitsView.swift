import SwiftUI
import TrailKit

struct UnitsView: View {
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let choice = Units.choice.value
        SheetPage {
            SettingsTitle(title: "Units")
            example.padding(.top, 12)
        } content: {
            GroupName("Distance and height")
            Segments(
                name: "Distance and height", choices: [(.miles, "Miles, feet"), (.kilometers, "Km, meters")],
                chosen: Units.choice.binding(\.length))
            GroupName("Pace on the trail")
            Segments(
                name: "Pace on the trail",
                choices: [
                    (.minutes, choice.length == .miles ? "Minutes a mile" : "Minutes a km"),
                    (.speed, choice.length == .miles ? "Miles an hour" : "Km an hour"),
                ], chosen: Units.choice.binding(\.pace))
            GroupName("Temperature")
            Segments(
                name: "Temperature", choices: [(.fahrenheit, "°F"), (.celsius, "°C")],
                chosen: Units.choice.binding(\.temperature))
            SmallPrint(
                "They start out as your iPhone has them, and your watch shows the same. The clock and the text size always follow your iPhone."
            )
        }
        .onMap(MapScene())
    }

    /// Made up, so it is no trail's name that stands over it.
    private var example: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A hike would look like this").fontWeight(.semibold)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), alignment: .topLeading), count: textSize.isAccessibilitySize ? 1 : 2),
                alignment: .leading, spacing: 12
            ) {
                Figure(value: Units.long(miles: 2.9), name: "loop")
                Figure(value: Units.height(70), name: "up in all")
                Figure(value: Units.pace(0.95), name: Units.paceName)
                Figure(value: Units.temperature(18), name: "now")
            }
        }
        .foregroundStyle(.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.mist, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("units-example")
    }
}
