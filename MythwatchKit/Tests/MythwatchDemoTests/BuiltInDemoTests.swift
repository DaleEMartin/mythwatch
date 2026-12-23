import Foundation
import MythwatchBackend
import MythwatchDomain
import MythwatchTestSupport
import Testing

@testable import MythwatchDemo

/// Fixed inputs: no bundle, no real clock. The URLs are never opened.
private let media = DemoMedia(
    clip: URL(fileURLWithPath: "/demo/demo-clip.ts"),
    stills: (1...4).map { URL(fileURLWithPath: "/demo/demo-still-\($0).jpg") },
    clipLength: .seconds(90))
private let now = Date(timeIntervalSince1970: 1_766_400_000)  // 22 December 2025

private func makeDemo() -> BuiltInDemo { BuiltInDemo(media: media, now: now) }

// MARK: - Conformance (SPEC §9)

struct DemoConformanceScenario: ConformanceScenario {
    let connection = BuiltInDemo.connection
    let absentID = RecordingID(rawValue: 9_999)
    var idWithBreaks: RecordingID { id(of: "The Long Voyage") }
    var idWithoutStoredPosition: RecordingID { id(of: "Spring Planting") }
    var idWithResumePosition: RecordingID? { id(of: "Autumn Harvest") }
    let idWithBookmark: RecordingID? = nil

    func makeAdapter() async throws -> any BackendAdapter { makeDemo().adapter }

    private func id(of name: String) -> RecordingID {
        DemoLibrary.make(media: media, now: now).first { $0.recording.subtitle == name || $0.recording.title == name }!
            .recording.id
    }
}

@Suite("Adapter conformance: the built-in demo")
struct DemoConformanceTests {
    /// The demo plays a clip inside the app, so its stream and preview URLs are file URLs, not
    /// URLs under its (unresolvable) address. That one check does not apply (SPEC §4 "Built-in backend").
    static let checks = AdapterConformance.Check.allCases.filter { $0 != .mediaURLsAreUnderBaseURL }

    @Test(arguments: checks)
    func passes(_ check: AdapterConformance.Check) async {
        let violations = await check.violations(in: DemoConformanceScenario())
        #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
    }
}

// MARK: - The demo itself

@Suite struct BuiltInDemoTests {
    @Test func isNamedDemoAndLivesAtAnAddressThatNeverResolves() {
        let demo = makeDemo()
        #expect(demo.name == "Demo")
        #expect(demo.connection == BuiltInDemo.connection)
        #expect(demo.connection.baseURL.host()?.hasSuffix(".invalid") == true)
        #expect(demo.info.hostName == "Demo")
    }

    @Test func offersRecordingsPositionsBreaksAndDeleteButNoLiveTV() {
        let adapter = makeDemo().adapter
        #expect(adapter.capabilities == [.recordings, .resumePosition, .bookmarks, .commercialBreaks, .deleteRecording])
        #expect(adapter.liveTV == nil)
        #expect(adapter.videoLibrary == nil)
    }

    @Test func listsSeriesOverTwoSeasonsAFilmAndAShowWithoutSeasons() async throws {
        let list = try await makeDemo().adapter.recordings.allRecordings()
        #expect(list.count >= 8)
        #expect(Set(list.filter { $0.title == "Garden Tales" }.compactMap(\.season)) == [1, 2])
        #expect(list.contains { $0.kind == .movie })
        #expect(list.contains { $0.season == nil && $0.kind != .movie })
        #expect(list.contains { $0.flags.contains(.watched) })
        #expect(list.contains { $0.flags.contains(.hasResumePosition) })
    }

    @Test func everyRecordingIsAsLongAsTheClipAndRecentlyRecorded() async throws {
        for r in try await makeDemo().adapter.recordings.allRecordings() {
            #expect(r.recordingEnd.timeIntervalSince(r.recordingStart) == 90, "\(r.title)")
            #expect(r.recordingStart < now && r.recordingStart > now.addingTimeInterval(-30 * 86_400), "\(r.title)")
        }
    }

    @Test func everyRecordingPlaysTheClipAndShowsAStill() async throws {
        let adapter = makeDemo().adapter
        for r in try await adapter.recordings.allRecordings() {
            #expect(adapter.media.streamURL(for: r) == media.clip)
            #expect(media.stills.contains(adapter.media.previewImageURL(for: r, maxWidth: 400)))
        }
    }

    @Test func synopsesCreditTheClip() async throws {
        for r in try await makeDemo().adapter.recordings.allRecordings() {
            #expect(r.synopsis?.contains("Big Buck Bunny") == true, "\(r.title)")
        }
    }

    @Test func positionsAndBreaksFallInsideTheClip() async throws {
        let adapter = makeDemo().adapter
        var sawBreaks = false
        for r in try await adapter.recordings.allRecordings() {
            if let resume = try await adapter.playbackState.resumePosition(for: r.id) {
                #expect(resume > .zero && resume < media.clipLength, "\(r.title)")
            }
            for b in try await adapter.markup.commercialBreaks(for: r.id) {
                sawBreaks = true
                #expect(b.end <= media.clipLength - .seconds(10), "\(r.title)")
            }
        }
        #expect(sawBreaks)
    }

    /// The film resumes inside a break, so resuming it skips the break at once (as in the UI tests).
    @Test func theFilmResumesInsideABreak() async throws {
        let adapter = makeDemo().adapter
        let film = try #require(try await adapter.recordings.allRecordings().first { $0.kind == .movie })
        let resume = try #require(try await adapter.playbackState.resumePosition(for: film.id))
        let breaks = try await adapter.markup.commercialBreaks(for: film.id)
        #expect(breaks.contains { $0.start <= resume && resume < $0.end })
    }

    @Test func writesLastAsLongAsTheDemoAndAFreshDemoStartsOver() async throws {
        let demo = makeDemo()
        let recordings = demo.adapter.recordings
        let first = try #require(try await recordings.allRecordings().first { !$0.flags.contains(.watched) })
        try await recordings.setWatched(true, id: first.id)
        try await demo.adapter.playbackState.setResumePosition(.seconds(12), for: first.id)
        let doomed = try #require(try await recordings.allRecordings().last)
        try await recordings.delete(id: doomed.id, allowRerecord: false)

        let after = try await recordings.allRecordings()
        #expect(after.first { $0.id == first.id }?.flags.isSuperset(of: [.watched, .hasResumePosition]) == true)
        #expect(!after.contains { $0.id == doomed.id })
        await #expect(throws: BackendError.notFound) { try await recordings.recording(id: doomed.id) }
        // The same demo gives the same adapter, so a reconnect keeps the changes.
        #expect(try await demo.adapter.recordings.allRecordings().map(\.id) == after.map(\.id))

        let fresh = try await makeDemo().adapter.recordings.allRecordings()
        #expect(fresh.contains { $0.id == doomed.id })
        #expect(fresh.first { $0.id == first.id }?.flags.contains(.watched) == false)
    }

    @Test func clearingAResumePositionClearsItsFlag() async throws {
        let adapter = makeDemo().adapter
        let id = try #require(DemoConformanceScenario().idWithResumePosition)
        try await adapter.playbackState.setResumePosition(nil, for: id)
        #expect(try await adapter.playbackState.resumePosition(for: id) == nil)
        #expect(try await adapter.recordings.recording(id: id).flags.contains(.hasResumePosition) == false)
    }

    @Test func bookmarksAreStored() async throws {
        let adapter = makeDemo().adapter
        let id = DemoConformanceScenario().idWithoutStoredPosition
        try await adapter.playbackState.setBookmark(.seconds(30), for: id)
        #expect(try await adapter.playbackState.bookmark(for: id) == .seconds(30))
        #expect(try await adapter.recordings.recording(id: id).flags.contains(.hasBookmark))
    }

    @Test func writesToAnUnknownRecordingThrowNotFound() async {
        let adapter = makeDemo().adapter
        let absent = RecordingID(rawValue: 9_999)
        await #expect(throws: BackendError.notFound) { try await adapter.recordings.setWatched(true, id: absent) }
        await #expect(throws: BackendError.notFound) { try await adapter.recordings.delete(id: absent, allowRerecord: true) }
        await #expect(throws: BackendError.notFound) {
            try await adapter.playbackState.setResumePosition(.seconds(1), for: absent)
        }
    }
}
