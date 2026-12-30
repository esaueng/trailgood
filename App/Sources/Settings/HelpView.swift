import SwiftUI
import TrailKit

/// The answers people need on a trail, so all of them are here with no signal. The website has more.
struct HelpView: View {
    @State private var open: String?

    var body: some View {
        SheetPage {
            SettingsTitle(title: "Help")
            CareNotice("In an emergency, call 911. TrailGood can’t call for help.")
        } content: {
            ForEach(Self.answers, id: \.group) { group in
                GroupName(group.group)
                SettingsList {
                    ForEach(group.answers, id: \.question) { question, answer in
                        Answer(question: question, answer: answer, isOpen: question == open) {
                            open = open == question ? nil : question
                        }
                    }
                }
            }
            GroupName("More")
            SettingsList {
                AwayLine("More answers", "Opens on trailgood.app.", to: "https://trailgood.app/support")
                AwayLine(
                    "Write to us", "A new email to support@trailgood.app. We see your email address when you send it.",
                    to: "mailto:support@trailgood.app")
            }
        }
        .onMap(MapScene())
    }

    private static let answers: [(group: String, answers: [(question: String, answer: String)])] = [
        (
            "Before the hike",
            [
                (
                    "Does it work with no signal?",
                    "Yes. The trails and closures of all Michigan are inside the app, and GPS works without a connection. Get the map of the region while you still have a signal. After that you need none."
                ),
                (
                    "Can I hike without the map?",
                    "Yes. You then see the trail and where you are, but no paths, small roads or streams around it. A map that is still on its way waits during the hike, and goes on by itself after it."
                ),
                (
                    "What do the lines on Mountain mean?",
                    "Each one joins places that are about as high. Where they are close together, it is steep. The button with the layers on the map changes to Mountain and back."
                ),
                (
                    "Why can’t I start a hike?",
                    "On a trail’s page a hike starts at that trail, so the app says when you are too far away. On a closed trail it can’t be started either. Without a trail you can start anywhere."
                ),
                (
                    "Can I hike without a trail?",
                    "Yes. Tap Hikes and then “Start a hike”. TrailGood saves where you walk, leads you back the way you came, and warns you near the closed parts it knows of. It can’t tell you when you leave a trail then."
                ),
                (
                    "Can I do the same hike again?",
                    "Yes. Open the hike in Hikes and tap “Save as a route”. The route is then in Plan. It stays on your iPhone, and on your Apple Watch if you have one. Where you were on a trail, it follows that trail. Elsewhere it follows the way you walked. We don’t know whose land that is or if it’s closed, so posted signs come first."
                ),
                (
                    "How do I send a trail, a route or a hike to someone?",
                    "Open it and tap the share button next to its name. Then choose AirDrop, Messages or whatever else you have. A trail goes as a link, a route and a hike as a file that TrailGood opens. The file of a hike shows where you walked."
                ),
                (
                    "Does “No closure listed” mean the trail is open?",
                    "No. It means that our source listed no closure on the date shown. For some trails no source reports closures at all, and the app then says “Closures unknown”. Posted signs always come first."
                ),
                (
                    "What does “May be private” mean?",
                    "We found nothing that says that everyone may walk on all of this trail. Its line on the map has dots, and its page says what we know. Follow the signs there. A trail without these words isn’t always on public land."
                ),
            ]
        ),
        (
            "On the trail",
            [
                (
                    "It says “Finding you” or “GPS signal lost”",
                    "Stay in the open, away from steep slopes and thick trees if you can. Finding you can take a few minutes. After the signal is lost, the map shows where you last were."
                ),
                (
                    "Why is there no way back?",
                    "The app shows a way back only when it knows one along the trails that stays clear of every closed part. On a hike without a trail it is the way you came, or next to a closed part the open trails there. There is none if a part of that is missing or was closed. The map still shows where you walked."
                ),
                (
                    "My iPhone turned off during a hike",
                    "Charge it and open TrailGood. What was recorded until shortly before then is still there. After a short time the hike goes on by itself. After more than an hour the app asks if you are still hiking."
                ),
            ]
        ),
        (
            "Something is wrong",
            [
                (
                    "A closure or a trail is wrong",
                    "Follow the signs there. Then write to us with the name of the trail, what is wrong, and how you know."
                )
            ]
        ),
    ]
}

private struct Answer: View {
    let question: String
    let answer: String
    let isOpen: Bool
    let tap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: tap) {
                HStack(spacing: 10) {
                    Text(question).fontWeight(.semibold).foregroundStyle(.ink).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.lake).accessibilityHidden(true)
                }
                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 56)
            }
            .buttonStyle(WordsButton())
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { Text(answer).foregroundStyle(.ink).padding(.horizontal, 16).padding(.bottom, 14) }
        }
    }
}
