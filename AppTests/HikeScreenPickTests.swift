import Foundation
import Testing

/// The hike screen that is picked on the watch or in Settings: the same on both, and the newest counts.
struct HikeScreenPickTests {
    private func setting(_ defaults: UserDefaults? = UserDefaults(suiteName: UUID().uuidString)) throws
        -> Setting<HikeScreenPick>
    {
        Setting("hikeScreen", in: try #require(defaults)) { HikeScreenPick(.ring, at: 0) }
    }

    @Test func theNewestCounts() throws {
        let setting = try setting()
        #expect(!setting.isChosen && setting.value.screen == .ring)
        setting.pick(.map, at: 100)
        setting.take(HikeScreenPick(.number, at: 99))
        #expect(setting.isChosen && setting.value == HikeScreenPick(.map, at: 100))
        setting.take(HikeScreenPick(.number, at: 101))
        #expect(setting.value.screen == .number)
        // The clock of the other one can be ahead. What the hiker does now still counts.
        setting.pick(.ring, at: 50)
        #expect(setting.value.screen == .ring && setting.value.at > 101)
    }

    /// The watch has another one by now, which this device hasn't heard of. The last tap counts, also on the one that is on here.
    @Test func aTapOnTheSameOneIsANewChoice() throws {
        let (phone, watch) = (try setting(), try setting())
        phone.pick(.ring, at: 100)
        watch.take(phone.value)
        watch.pick(.map, at: 200)
        phone.pick(.ring, at: 300)
        let (said, answered) = (phone.value, watch.value)
        watch.take(said)
        phone.take(answered)
        #expect(phone.value == HikeScreenPick(.ring, at: 300) && watch.value == phone.value)
    }

    /// Ring is what everybody has at first, but it is a choice too.
    @Test func aRingFromTheOtherDeviceIsAChoice() throws {
        let setting = try setting()
        setting.take(HikeScreenPick(.ring, at: 0))
        #expect(setting.isChosen)
    }

    @Test func bothEndWithTheSame() throws {
        let (phone, watch) = (try setting(), try setting())
        phone.pick(.map, at: 100)
        watch.pick(.number, at: 100)
        let (said, answered) = (phone.value, watch.value)
        watch.take(said)
        phone.take(answered)
        #expect(phone.value == watch.value)
        // Nothing goes back and forth from here.
        #expect(!phone.value.isNewer(than: watch.value) && !watch.value.isNewer(than: phone.value))
    }

    @Test func staysAfterTheAppIsClosedAndReadsTheFirstVersion() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        try setting(defaults).pick(.number, at: 7)
        #expect(try setting(defaults).value == HikeScreenPick(.number, at: 7))
        defaults.set(Data(#""map""#.utf8), forKey: "hikeScreen")
        #expect(try setting(defaults).value == HikeScreenPick(.map, at: 0))
    }

    @Test func goesOverTheLinkAndHarmsNoOlderApp() throws {
        let pick = HikeScreenPick(.map, at: 1_798_000_000.25)
        #expect(HikeLink.Word(HikeLink.Word(screen: pick).context).screen == pick)
        // Nobody has picked one, or the app there is older.
        #expect(HikeLink.Word().context.isEmpty && HikeLink.Word([:]).screen == nil)
        // One that only a newer app has.
        let unknown: [String: Any] = [
            HikeLink.hikeScreen: Data(#"{"screen":"compass","at":5}"#.utf8),
            HikeLink.units: try JSONEncoder().encode(UnitChoice(length: .miles, temperature: .celsius)),
        ]
        #expect(HikeLink.Word(unknown).screen == nil && HikeLink.Word(unknown).units != nil)
        #expect(HikeLink.Word([HikeLink.hikeScreen: "map"]).screen == nil)
    }
}
