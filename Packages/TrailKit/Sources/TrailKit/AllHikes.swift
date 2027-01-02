import Foundation

/// What is done with all saved hikes in one go. Never with one that is still under way: that has no end yet.
extension HikeStore {
    /// GPX files of all saved hikes.
    public struct Export: Sendable, Equatable {
        /// The newest first, each with the name of the hike, its line and its times.
        public var files: [URL] = []
        /// These have no line, as GPS never found the hiker, so there is no file.
        public var withoutLine: [HikeRecording] = []
        /// These couldn't be read or written.
        public var failed: [HikeRecording] = []
    }

    /// Writes a GPX file for each saved hike. It reads every recording, so not on the main thread.
    ///
    /// - Parameter folder: Is made, and may not have anything else in it.
    /// - Throws: When the folder can't be made, or the task was cancelled.
    public func export(to folder: URL, calendar: Calendar = .current) throws -> Export {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var export = Export()
        var names: Set<String> = []
        for hike in all() where hike.endedAt != nil {
            try Task.checkCancellation()
            // What was read of one hike is gone before the next.
            autoreleasepool {
                do {
                    let fixes = try track(of: hike)
                    guard !fixes.isEmpty else { return export.withoutLine.append(hike) }
                    let file = folder.appending(path: Self.fileName(of: hike, calendar: calendar, unlike: &names))
                    try Data(HikeGPX.string(name: hike.hikeName, fixes: fixes).utf8).write(to: file, options: .atomic)
                    export.files.append(file)
                } catch {
                    export.failed.append(hike)
                }
            }
        }
        return export
    }

    /// "2026-12-20 Cedar Run Nature Trail.gpx", with a number after the name when there is one like it.
    static func fileName(of hike: HikeRecording, calendar: Calendar, unlike names: inout Set<String>) -> String {
        let date = calendar.dateComponents(
            [.year, .month, .day], from: Date(timeIntervalSince1970: hike.startedAt))
        let day = String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
        // A route has any name the hiker likes.
        let bad = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
        var name = hike.hikeName.components(separatedBy: bad).joined(separator: "-")
        while name.utf8.count > 150 { name.removeLast() }
        let start = "\(day) \(name)".trimmingCharacters(in: .whitespaces)
        var (full, number) = (start, 1)
        // Most disks take "a" and "A" for the same.
        while !names.insert(full.lowercased()).inserted {
            number += 1
            full = "\(start) \(number)"
        }
        return "\(full).gpx"
    }

    /// When deleting all of them couldn't even begin.
    public func noneDeleted(except kept: Set<HikeRecording.ID> = []) -> DeletedHikes {
        DeletedHikes(left: savedOrDamaged().filter { !kept.contains($0) })
    }

    /// Deletes every saved hike, also one whose file is damaged and that is on no list.
    ///
    /// - Parameters:
    ///   - these: Only those of them. Nil for all there are now.
    ///   - kept: These stay, whatever is wrong with them.
    /// - Returns: What is gone, and what couldn't be deleted.
    public func deleteAll(
        of these: Set<HikeRecording.ID>? = nil, except kept: Set<HikeRecording.ID> = []
    ) -> (gone: [HikeRecording.ID], left: [HikeRecording.ID]) {
        var (gone, left): ([HikeRecording.ID], [HikeRecording.ID]) = ([], [])
        for id in savedOrDamaged() where !kept.contains(id) && these?.contains(id) != false {
            do {
                try deleteFolder(of: id)
                gone.append(id)
            } catch {
                left.append(id)
            }
        }
        // Also of one that never got its own folder.
        left += tidyReplacements().filter { !hasFolder($0) && !left.contains($0) }
        return (gone, left)
    }
}

/// What came of deleting all hikes.
public struct DeletedHikes: Sendable, Equatable {
    public var gone: [HikeRecording.ID] = []
    /// Still in the app, as their files couldn't be deleted.
    public var left: [HikeRecording.ID] = []
    /// Still in the app, as they couldn't be removed from Apple Health now. Once deleted here nobody could try that again.
    public var leftForHealth: [HikeRecording.ID] = []
    /// So many are deleted here, but may still be in Apple Health: the watch saved them there, or they weren't found.
    public var maybeInHealth = 0
}

extension HealthSaver {
    /// Deletes every saved hike. One that comes from the watch meanwhile stays: nobody has seen it yet.
    ///
    /// - Parameters:
    ///   - alsoFromHealth: Their workouts go too, as far as this device may remove them.
    ///   - kept: Such as the one under way.
    public func deleteAll(alsoFromHealth: Bool, except kept: Set<HikeRecording.ID> = []) async -> DeletedHikes {
        var result = DeletedHikes()
        let these = Set(store.savedOrDamaged())
        if alsoFromHealth {
            for hike in store.all() where hike.endedAt != nil && these.contains(hike.id) && !kept.contains(hike.id) {
                if let workout = hike.healthWorkout {
                    do {
                        if try await !remove(workout) { result.maybeInHealth += 1 }
                    } catch {
                        guard hike.isWorkoutOfWatch == true else {
                            result.leftForHealth.append(hike.id)
                            continue
                        }
                        // Trying again may never help.
                        result.maybeInHealth += 1
                    }
                }
                // Notes a workout that has come from the watch meanwhile. What fails is tried again below.
                if (try? store.delete(hike, alsoFromHealth: true)) != nil { result.gone.append(hike.id) }
            }
        }
        let rest = store.deleteAll(of: these, except: kept.union(result.leftForHealth))
        result.gone += rest.gone
        result.left = rest.left
        return result
    }
}
