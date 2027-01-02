import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import TrailKit

/// When the app sends photos for others, and what the account they share with routes does with them. What is sent and what comes back is
/// tested in TrailKit.
@MainActor
struct PhotoSendingTests {
    private final class Asked: Sendable {
        let all = Mutex<[String]>([])
        let noConnection = Mutex(false)
        let noDeletion = Mutex(false)
        let hasEnded = Mutex(false)
        /// With which Apple Account the hiker signs in, and what the service says of it.
        let user = Mutex("a")
        let standing = Mutex<[String: [PhotoStanding.One]]>([:])
        func ask(_ what: String) { all.withLock { $0.append(what) } }
    }
    private struct Routes: RouteBox {
        let asked: Asked
        func list() async throws(RouteBoxProblem) -> Data { Data(#"{"format":1,"routes":[]}"#.utf8) }
        func signIn(_ proof: SignInProof) async throws(RouteBoxProblem) -> String {
            asked.ask("sign-in")
            asked.hasEnded.withLock { $0 = false }
            return asked.user.withLock { $0 }
        }
        func publish(_ route: PublishedRoute, as session: String) async throws(RouteBoxProblem) {
            asked.ask("publish")
        }
        func takeBack(_ id: PublishedRoute.ID, as session: String) async throws(RouteBoxProblem) {}
        func standing(as session: String) async throws(RouteBoxProblem) -> Standing {
            Standing(blocked: false, routes: [])
        }
        func report(_ id: PublishedRoute.ID, for reason: String) async throws(RouteBoxProblem) {}
        func deleteAccount(_ proof: SignInProof) async throws(RouteBoxProblem) -> Bool {
            asked.ask("delete")
            if asked.noDeletion.withLock({ $0 }) { throw .notNow }
            return true
        }
    }
    private struct Photos: SentPhotoBox {
        let asked: Asked
        private func ask(_ what: String) throws(SentPhotoProblem) {
            asked.ask(what)
            if asked.noConnection.withLock({ $0 }) { throw .noConnection }
            if asked.hasEnded.withLock({ $0 }) { throw .signIn }
        }
        func send(_ photo: PhotoForOthers, asked: Int, as session: String) async throws(SentPhotoProblem) {
            try ask("send")
        }
        func takeBack(_ id: PhotoForOthers.ID, as session: String) async throws(SentPhotoProblem) {
            try ask("take-back")
        }
        func standing(as session: String) async throws(SentPhotoProblem) -> PhotoStanding {
            try ask("standing")
            return PhotoStanding(photos: asked.standing.withLock { $0[session] })
        }
    }
    private final class Safe: SessionSafe {
        let kept = Mutex<AccountSession?>(nil)
        var session: AccountSession? { kept.withLock { $0 } }
        func keep(_ session: AccountSession?) throws { kept.withLock { $0 = session } }
    }
    private struct Apple: AppleSignIn {
        let asked: Asked
        func ask() async throws(SignInTrouble) -> SignInProof {
            SignInProof(token: "token", nonce: .init(), code: "code", user: asked.user.withLock { $0 })
        }
    }
    private struct Finder: PrivatePartsFinder {
        var found: [CGRect]? = []
        func parts(of image: CGImage) async -> [PhotoBlur]? { found?.map { PhotoBlur($0, isFound: true) } }
    }

    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let box = Asked()
    private let safe = Safe()
    private let hikers: HikerRoutes
    private let photos: PhotoSending
    private var asked: [String] { box.all.withLock { $0 } }

    init() {
        hikers = HikerRoutes(Self.routes(in: folder, box, safe), pause: .milliseconds(100))
        hikers.mayConnect = { true }
        photos = PhotoSending(Self.photos(in: folder, box, hikers), hikers, pause: .milliseconds(100))
    }
    private static func routes(in folder: URL, _ box: Asked, _ safe: Safe) -> HikerRoutes.Parts {
        HikerRoutes.parts(
            in: folder.appending(path: "Published"), keys: [], box: Routes(asked: box), safe: safe,
            signIn: Apple(asked: box))
    }
    private static func photos(in folder: URL, _ box: Asked, _ hikers: HikerRoutes) -> PhotoSending.Parts? {
        PhotoSending.parts(
            in: folder.appending(path: "SentPhotos"), box: Photos(asked: box), finder: Finder(), hikers)
    }

    private func offer(of photo: UUID = UUID(), hike: UUID = UUID()) -> SentPhotos.Offer {
        SentPhotos.Offer(
            PhotoForOthers(
                trail: "a", at: Coordinate(latitude: 44.5, longitude: -84.7), month: "2026-12", picture: Data([1])),
            small: nil, of: photo, hike: hike)
    }
    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue())
    }

    /// What the app says to Apple changes on the same day as the switch: neither before nor later.
    @Test func thePrivacyManifestNamesPhotosOnceTheyAreLive() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../../App/Resources/PrivacyInfo.xcprivacy")
        let all = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        let types = try #require((all as? [String: Any])?["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let photos = types.first {
            $0["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypePhotosorVideos"
        }
        #expect((photos != nil) == HikerPhotos.isLive)
        // They belong to an account.
        #expect(photos?["NSPrivacyCollectedDataTypeLinked"] as? Bool ?? true)
    }

    /// Merging all of this may change nothing for anybody.
    @Test func switchedOffItDoesNothing() async throws {
        #expect(!HikerPhotos.isLive)
        let account = HikerRoutes(nil)
        let off = PhotoSending(account)
        account.mayConnect = { true }
        account.isInFront = true
        account.cameToFront()
        off.run(asksHowTheyStand: true)
        try off.agree()
        try off.send([offer()])
        try off.forget(photo: UUID())
        try off.forget { _ in true }
        #expect(
            !off.isOffered && !off.isBusy && !off.isAgreed && off.entries.isEmpty
                && off.photosToSend([], of: UUID()) == nil)
        #expect(account.other == nil && !off.needsSignIn)
        let live = URL.applicationSupportDirectory.appending(path: "SentPhotos")
        #expect(!FileManager.default.fileExists(atPath: live.path))
    }

    @Test func aPhotoGoesOnlyAfterAYesAndASignIn() async throws {
        #expect(throws: SentPhotos.Problem.notAgreed) { try photos.send([offer()]) }
        try photos.agree()
        #expect(photos.isAgreed)
        let photo = UUID()
        try photos.send([offer(of: photo)])
        try await until { !photos.isBusy }
        #expect(asked.isEmpty && photos.needsSignIn && photos.entry(of: photo)?.state == .sending)
        try await hikers.signIn()
        hikers.run()
        try await until { photos.entry(of: photo)?.state == .waiting }
        #expect(asked == ["sign-in", "send"] && !photos.needsSignIn)
    }

    /// Who has never published a route has no folder for them. The next start must not take the session for one of before.
    @Test func staysSignedInWithoutAnyRoute() async throws {
        try await hikers.signIn()
        let again = HikerRoutes(Self.routes(in: folder, box, safe))
        #expect(again.isSignedIn)
    }

    @Test func aHikeStopsIt() async throws {
        try await hikers.signIn()
        try photos.agree()
        hikers.mayConnect = { false }
        hikers.isInFront = true
        try photos.send([offer()])
        hikers.stop()
        hikers.cameToFront()
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked == ["sign-in"] && photos.entries.map(\.state) == [.sending])
        // After it, by itself.
        hikers.mayConnect = { true }
        try await until { photos.entries.map(\.state) == [.waiting] }
    }

    @Test func triesAgainUntilItWorks() async throws {
        try await hikers.signIn()
        try photos.agree()
        box.noConnection.withLock { $0 = true }
        hikers.isInFront = true
        try photos.send([offer()])
        try await until { asked.count { $0 == "send" } >= 3 }
        #expect(photos.problem == .noConnection)
        box.noConnection.withLock { $0 = false }
        try await until { photos.entries.map(\.state) == [.waiting] }
        // The app is left: nothing more by itself.
        box.noConnection.withLock { $0 = true }
        try photos.takeBack(try #require(photos.entries.first).id)
        hikers.isInFront = false
        try await until { !photos.isBusy }
        let last = asked.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked.count <= last + 1)
    }

    @Test func aSessionThatHasEndedIsKnownOnBothPages() async throws {
        try await hikers.signIn()
        try photos.agree()
        box.hasEnded.withLock { $0 = true }
        try photos.send([offer()])
        try await until { photos.problem == .signIn && !photos.isBusy }
        #expect(!hikers.isSignedIn && photos.needsSignIn)
        try await hikers.signIn()
        hikers.run()
        try await until { photos.entries.map(\.state) == [.waiting] }
    }

    @Test func theAccountTakesThemAlong() async throws {
        try await hikers.signIn()
        try photos.agree()
        try photos.send([offer(), offer()])
        try await until { photos.entries.map(\.state) == [.waiting, .waiting] }
        #expect(try await hikers.deleteAccount())
        #expect(photos.entries.isEmpty && !photos.isAgreed && !hikers.isSignedIn)
    }

    /// Nobody knows whether it is deleted. A new photo says that the hiker wants the account after all.
    @Test func afterADeletionWithoutAnAnswerNothingIsKnown() async throws {
        try await hikers.signIn()
        try photos.agree()
        try photos.send([offer()])
        try await until { photos.entries.map(\.state) == [.waiting] }
        box.noConnection.withLock { $0 = true }
        box.noDeletion.withLock { $0 = true }
        await #expect(throws: RouteBoxProblem.notNow) { try await hikers.deleteAccount() }
        let entry = try #require(photos.entries.first)
        #expect(hikers.isLeaving && photos.isUnsure(entry))
        box.noConnection.withLock { $0 = false }
        try photos.send([offer()])
        #expect(!hikers.isLeaving && !photos.isUnsure(entry))
    }

    /// The hiker has changed the Apple Account of this iPhone. What they have sent before is still there, and the app says so.
    @Test func whatWasSentWithAnotherAccountIsNotForgotten() async throws {
        try await hikers.signIn()
        try photos.agree()
        try photos.send([offer(), offer()])
        try await until { photos.entries.map(\.state) == [.waiting, .waiting] && !photos.isBusy }
        let (one, two) = (photos.entries[0], photos.entries[1])
        #expect(photos.isSignedIn && !photos.isOfAnother(one))
        box.user.withLock { $0 = "b" }
        box.standing.withLock { $0 = ["b": []] }
        // Neither can it be deleted with the other one.
        await #expect(throws: HikerRoutes.AnotherAccount.self) { try await hikers.deleteAccount() }
        #expect(!asked.contains("delete") && photos.entries == [one, two])

        try await hikers.signIn()
        photos.run(asksHowTheyStand: true)
        try await until { asked.contains("standing") && !photos.isBusy }
        #expect(photos.entries == [one, two] && photos.isOfAnother(one) && !photos.needsOtherAccount)
        #expect(photos.textBeforeDeleting([one])?.contains("once you sign in with the Apple Account") == true)
        hikers.isInFront = true
        try photos.takeBack(one.id)
        try await until { !photos.isBusy }
        try await Task.sleep(for: .milliseconds(300))
        #expect(photos.entries.map(\.state) == [.takingBack, .waiting] && !asked.contains("take-back"))
        #expect(photos.needsOtherAccount && !photos.isWaiting && !photos.needsSignIn && photos.problem == nil)

        #expect(try await hikers.deleteAccount())
        #expect(photos.entries.map(\.id) == [one.id, two.id] && !hikers.isSignedIn)
        box.user.withLock { $0 = "a" }
        try await hikers.signIn()
        hikers.run()
        try await until { photos.entries.map(\.id) == [two.id] }
        #expect(asked.contains("take-back") && !photos.isOfAnother(two))
    }

    @Test func aDamagedListTakesAllBack() async throws {
        try await hikers.signIn()
        try photos.agree()
        try photos.send([offer()])
        try await until { photos.entries.map(\.state) == [.waiting] && !photos.isBusy }
        let id = photos.entries[0].id
        try Data("{".utf8).write(to: folder.appending(path: "SentPhotos/sent.json"))
        box.noConnection.withLock { $0 = true }
        photos.cameToFront()
        photos.run()
        #expect(photos.takesAllBack && photos.isWaiting && photos.textBeforeDeleting([]) == SentPhotoWords.allGo)
        try await until { !photos.isBusy }
        #expect(photos.takesAllBack && photos.problem == .noConnection)
        box.noConnection.withLock { $0 = false }
        box.standing.withLock { $0 = ["a": [.init(id: id, state: "published")]] }
        photos.run()
        try await until { asked.contains("take-back") && !photos.isBusy }
        #expect(photos.entries.isEmpty && !photos.takesAllBack && photos.loss != nil && !photos.isWaiting)
        #expect(photos.textBeforeDeleting([]) == nil)
    }

    @Test func whatWasOfADeletedHikeIsTakenBack() async throws {
        try await hikers.signIn()
        try photos.agree()
        let (hike, photo) = (UUID(), UUID())
        try photos.send([offer(hike: hike), offer(of: photo), offer()])
        try await until { photos.entries.allSatisfy { $0.state == .waiting } && !photos.isBusy }
        #expect(photos.entries(of: hike).count == 1)
        try photos.forget { $0 == hike }
        try photos.forget(photo: photo)
        try await until { photos.entries.count == 1 }
        #expect(asked.count { $0 == "take-back" } == 2)
    }

    // MARK: Getting them ready

    /// A picture with a frame, as a file. Drawn here.
    private func picture(_ name: String, _ width: Int = 900, _ height: Int = 700) throws -> URL {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.3, green: 0.6, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for x in stride(from: 0, to: width, by: 20) {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 10, height: height))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let file = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(file))
        return url
    }

    private func chosen(_ file: URL) throws -> PhotosToSend.Chosen {
        let places = (0..<5).map { Coordinate(latitude: 44.5, longitude: -84.7 + Double($0) * 0.001) }
        let trails = TrailNetwork(hikes: [
            Hike(
                id: "a", name: "Aspen Trail", place: "", shape: .oneWay, trailMiles: 1,
                access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
                confidence: .unverified, issues: [], lines: [places])
        ])
        let walked = WalkedTimes(
            stays: places.enumerated().map {
                .init(from: Double($0), to: Double($0), place: $1, along: Double($0) * 79)
            })
        let spot = PhotoSpot(place: places[2], along: 158)
        return PhotosToSend.Chosen(
            photo: HikePhoto(takenAt: 1, spot: spot, addedAt: 1), file: file,
            places: try #require(PhotoPlaces(around: spot, walked: walked, on: trails, of: "a")), month: "2026-12")
    }

    @Test func whatTheHikerSeesIsWhatGoes() async throws {
        let (one, two) = (try chosen(try picture("1.jpg")), try chosen(try picture("2.jpg")))
        let box = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let hike = UUID()
        let ready = PhotosToSend([one, two], of: hike, finder: Finder(found: [box]))
        #expect(ready.offers == nil)
        await ready.prepare(one.photo.id)
        #expect(ready.offers == nil && ready[one.photo.id]?.blurs?.map(\.box) == [PhotoBlur(box).box])
        await ready.prepare(two.photo.id)
        // Ready isn't seen: nothing goes before its picture was on the screen.
        for draft in ready.drafts {
            #expect(draft.isReady && !draft.isSeen && ready.offers == nil)
            ready.saw(try #require(draft.ready).picture, of: draft.id)
        }
        let first = try #require(ready.drafts.first)
        #expect(first.isReady && first.wasLookedAt && first.at == one.places.first)
        ready.move(first.id, to: 0)
        ready.move(first.id, to: 1000)
        let offers = try #require(ready.offers)
        #expect(offers.map(\.of) == [one.photo.id, two.photo.id] && offers.allSatisfy { $0.hike == hike })
        #expect(offers[0].photo.picture == first.ready?.picture && offers[0].photo.at == one.places.all[0].at)
        #expect(offers[1].photo.at == two.places.all[two.places.first].at && offers[0].photo.trail == "a")
        // Another ID than that of the photo here, and another one for each.
        #expect(Set(offers.map(\.photo.id)).count == 2)

        // With another blur it isn't ready until that is in the picture.
        ready.set([], of: first.id)
        #expect(ready.offers == nil)
        try await until { ready.drafts[0].isReady }
        // The one of before was on the screen, and that doesn't count.
        #expect(ready.offers == nil)
        ready.saw(try #require(ready.drafts[0].ready).picture, of: first.id)
        #expect(ready.drafts[0].ready != first.ready)
        ready.leaveOut(first.id)
        #expect(ready.offers?.map(\.of) == [two.photo.id])
        ready.leaveOut(two.photo.id)
        #expect(ready.offers == nil)
    }

    /// The last ones count, however many changes come while one is drawn.
    @Test func theLastBlursAreInThePicture() async throws {
        let one = try chosen(try picture("1.jpg", 2000, 1500))
        let ready = PhotosToSend([one], of: UUID(), finder: Finder())
        await ready.prepare(one.photo.id)
        var blurs: [PhotoBlur] = []
        for step in 0..<6 {
            blurs.append(PhotoBlur(CGRect(x: 0.1 * Double(step), y: 0.2, width: 0.1, height: 0.1)))
            ready.set(blurs, of: one.photo.id)
            try await Task.sleep(for: .milliseconds(15))
        }
        try await until { ready.drafts[0].isReady }
        ready.saw(try #require(ready.drafts[0].ready).picture, of: one.photo.id)
        #expect(try ready.offers?[0].photo.picture == ReadyPhoto(of: one.file, blurs: blurs).picture)
    }

    @Test func saysWhenItCouldNotLookOrCannotSend() async throws {
        let (one, small) = (try chosen(try picture("1.jpg")), try chosen(try picture("2.jpg", 900, 150)))
        let ready = PhotosToSend([one, small], of: UUID(), finder: Finder(found: nil))
        for id in ready.drafts.map(\.id) { await ready.prepare(id) }
        #expect(ready.drafts.map(\.wasLookedAt) == [false, false] && ready.drafts[0].isReady)
        #expect(ready.drafts[1].problem == .isTooSmall && ready.offers == nil)
        #expect(SentPhotoWords.blurred([], wasLookedAt: false).hasPrefix("We couldn’t look for faces"))
    }

    // MARK: The words

    /// share/photos/words.js has them too, with plain apostrophes.
    @Test func theReasonsAreThoseOfTheService() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../../share/photos/words.js")
        let words = try String(contentsOf: file, encoding: .utf8)
        var found: [String: String] = [:]
        for match in words.matches(of: /\n  ([a-z]+):\s+"([^"]+)"/) {
            found[String(match.1)] = String(match.2).replacing("'", with: "’")
        }
        let outcomes = ["waits", "person", "held"]
        #expect(Set(outcomes).subtracting(["person"]).isSubset(of: Set(found.keys)))
        let reasons = SentPhotos.State.reasons
        for (reason, text) in found where !outcomes.contains(reason) || reason == "person" {
            #expect(reasons[reason] == text, "\(reason)")
        }
        #expect(SentPhotos.State.waiting.long == found["waits"])
        for reason in ["other", "a new one", ""] { #expect(SentPhotos.State.refused(reason).long == found["held"]) }
        for reason in ["place", "double", "copyright"] { #expect(found[reason] != nil, "\(reason)") }
    }

    /// What the law, Apple and the service want to have said before the first photo, with the number 1.
    @Test func theQuestionSaysAllThatItHasTo() {
        #expect(HikerPhotos.asked == 1 && SentPhotoWords.companies == ["Cloudflare"])
        let first = SentPhotoWords.question.map(\.text).joined(separator: " ")
        for company in SentPhotoWords.companies { #expect(first.contains(company)) }
        for words in [
            "you took yourself", "show them to other hikers until you take them back", "No children",
            "nobody who hasn’t agreed", "in the background", "take a photo back at any time", "it’s deleted",
            "against the law can be kept even then", "together with your other photos", "reported to the authorities",
            "a person at TrailGood",
        ] { #expect(first.contains(words), "\(words)") }
        #expect(SentPhotoWords.promise(1).contains("18 or older and took this photo yourself"))
        #expect(SentPhotoWords.promise(2).contains("these photos"))
        let all = SentPhotoWords.more.map(\.text).joined(separator: " ")
        for words in [
            "computer model at Cloudflare, which can be wrong", "a person at TrailGood looks at every photo",
            "a few days", "parental controls",
        ] {
            #expect(all.contains(words), "\(words)")
        }
        for count in [1, 2] { #expect(SentPhotoWords.promise(count).contains("agree to the rules")) }
    }

    @Test func saysTheMonthAndWhatGoesWithAHike() {
        #expect(SentPhotoWords.month("2026-12") == "December 2026" && SentPhotoWords.month("2027-01") == "January 2027")
        func entry(_ state: SentPhotos.State) -> SentPhotos.Entry { .init(id: "a", state: state) }
        #expect(SentPhotoWords.beforeDeleting([entry(.refused("home")), entry(.takingBack)]) == nil)
        #expect(SentPhotoWords.beforeDeleting([entry(.published)])?.hasPrefix("The photo you sent") == true)
        #expect(SentPhotoWords.beforeDeleting([entry(.hidden), entry(.waiting)])?.hasPrefix("The 2 photos") == true)
        let all = [entry(.hidden), entry(.waiting), entry(.takingBack)]
        for (others, end) in [(0, "taken back too."), (1, "sent them with."), (2, "sent them with.")] {
            let text = SentPhotoWords.beforeDeleting(all, ofAnother: Array(all.prefix(others)))
            #expect(text?.hasPrefix("The 2 photos") == true && text?.hasSuffix(end) == true, "\(others)")
        }
    }
}
