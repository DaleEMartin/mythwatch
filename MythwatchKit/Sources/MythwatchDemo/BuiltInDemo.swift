import Foundation
import MythwatchBackend
import MythwatchDomain
import Synchronization

/// The media the demo plays and shows, bundled with the app (SPEC §4 "Built-in backend"). The
/// app passes bundle URLs; tests pass URLs that are never opened.
public struct DemoMedia: Sendable {
    /// The clip every demo recording plays.
    public let clip: URL
    /// Still frames from the clip, used as the recordings' preview images. Must not be empty.
    public let stills: [URL]
    /// How long the clip runs. Every demo recording is this long.
    public let clipLength: Duration

    public init(clip: URL, stills: [URL], clipLength: Duration) {
        precondition(!stills.isEmpty, "DemoMedia needs at least one still")
        self.clip = clip
        self.stills = stills
        self.clipLength = clipLength
    }
}

/// The built-in demo: invented recordings that play a bundled clip, so the app can be tried
/// without a MythTV backend (TestFlight review, SPEC §4 "Built-in backend"). Changes made in the
/// demo last while the app runs; each launch makes a new demo, so it starts over.
public struct BuiltInDemo: BuiltInBackend {
    /// The address saved in settings while the demo is in use. `.invalid` never resolves, so
    /// nothing can reach a real host through it.
    public static let connection = BackendConnection(baseURL: URL(string: "http://demo.mythwatch.invalid:6544")!)

    public var connection: BackendConnection { Self.connection }
    public let name = "Demo"
    public let info: BackendInfo
    public let adapter: any BackendAdapter

    /// - Parameter now: when the demo starts; recordings are dated in the weeks before it.
    public init(media: DemoMedia, now: Date) {
        let adapter = DemoAdapter(media: media, entries: DemoLibrary.make(media: media, now: now))
        self.adapter = adapter
        info = BackendInfo(version: adapter.version, hostName: "Demo")
    }
}

// MARK: - Adapter

/// One demo recording with what is stored about it.
struct DemoEntry: Sendable {
    var recording: Recording
    var resume: Duration?
    var bookmark: Duration?
    var breaks: [CommercialBreak]
}

/// The demo's in-memory backend: every service over one store, so a write through one is seen
/// through the others.
final class DemoAdapter: BackendAdapter, RecordingsService, PlaybackStateService, MarkupService, MediaLocator {
    private let demoMedia: DemoMedia
    private let store: Mutex<[DemoEntry]>

    init(media: DemoMedia, entries: [DemoEntry]) {
        demoMedia = media
        store = Mutex(entries)
    }

    let version = BackendVersion(major: 0, minor: 0, raw: "Demo")
    let capabilities: BackendCapabilities = [.recordings, .resumePosition, .bookmarks, .commercialBreaks, .deleteRecording]
    var recordings: any RecordingsService { self }
    var playbackState: any PlaybackStateService { self }
    var markup: any MarkupService { self }
    var media: any MediaLocator { self }
    var liveTV: (any LiveTVService)? { nil }
    var videoLibrary: (any VideoLibraryService)? { nil }

    // MARK: RecordingsService

    func allRecordings() async throws -> [Recording] {
        store.withLock { $0.map(Self.view) }
    }

    func recording(id: RecordingID) async throws -> Recording {
        try store.withLock { entries in
            guard let entry = entries.first(where: { $0.recording.id == id }) else { throw BackendError.notFound }
            return Self.view(entry)
        }
    }

    func setWatched(_ watched: Bool, id: RecordingID) async throws {
        try update(id) { entry in
            if watched { entry.recording.flags.insert(.watched) } else { entry.recording.flags.remove(.watched) }
        }
    }

    /// Removes the recording for the rest of the run.
    func delete(id: RecordingID, allowRerecord: Bool) async throws {
        try store.withLock { entries in
            guard let index = entries.firstIndex(where: { $0.recording.id == id }) else { throw BackendError.notFound }
            entries.remove(at: index)
        }
    }

    // MARK: PlaybackStateService

    func resumePosition(for id: RecordingID) async throws -> Duration? { try read(id).resume }
    func setResumePosition(_ position: Duration?, for id: RecordingID) async throws {
        try update(id) { $0.resume = position }
    }
    func bookmark(for id: RecordingID) async throws -> Duration? { try read(id).bookmark }
    func setBookmark(_ position: Duration?, for id: RecordingID) async throws {
        try update(id) { $0.bookmark = position }
    }

    // MARK: MarkupService

    func commercialBreaks(for id: RecordingID) async throws -> [CommercialBreak] { try read(id).breaks }

    // MARK: MediaLocator

    func streamURL(for recording: Recording) -> URL { demoMedia.clip }

    /// The demo recordings carry no artwork references.
    func artworkURL(for reference: ArtworkReference, maxWidth: Int) -> URL? { nil }

    func previewImageURL(for recording: Recording, maxWidth: Int) -> URL {
        demoMedia.stills[recording.id.rawValue % demoMedia.stills.count]
    }

    // MARK: Private

    /// The recording as listed: the position flags follow what is stored.
    private static func view(_ entry: DemoEntry) -> Recording {
        var r = entry.recording
        r.flags.subtract([.hasResumePosition, .hasBookmark])
        if entry.resume != nil { r.flags.insert(.hasResumePosition) }
        if entry.bookmark != nil { r.flags.insert(.hasBookmark) }
        return r
    }

    private func read(_ id: RecordingID) throws -> DemoEntry {
        try store.withLock { entries in
            guard let entry = entries.first(where: { $0.recording.id == id }) else { throw BackendError.notFound }
            return entry
        }
    }

    private func update(_ id: RecordingID, _ change: (inout DemoEntry) -> Void) throws {
        try store.withLock { entries in
            guard let index = entries.firstIndex(where: { $0.recording.id == id }) else { throw BackendError.notFound }
            change(&entries[index])
        }
    }
}
