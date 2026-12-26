# Mythwatch specification

Mythwatch is a native Apple TV client for MythTV. This document is the contract for implementers.
Read it with:

- `docs/BACKEND-V35.md`: the v35 wire contract (endpoints, JSON shapes, quirks).
- `docs/TASKS.md`: the ordered task list with tests to write first.
- `CLAUDE.md`: working rules for implementing agents.

Type and member names here are normative. Exact Swift spelling may change where the compiler
requires it; when it does, update this file in the same commit.

## 1. Scope

**First release**

- Connect to one MythTV backend over its HTTP services API (default port 6544).
- Browse recordings: Continue Watching and Recently Recorded shelves, a shows grid, a show page
  with episodes by season, an episode detail page.
- Play a recording with standard controls: play/pause, skip forward/back, scrub, resume, audio
  and subtitle track selection, info panel.
- Commercial skipping: auto-skip with undo (default), skip button, or off.
- Write back: resume position, bookmark, watched status, delete.
- Settings: backend address, connection test, playback and commercial-skip options.

**Designed for, not built yet:** more backend versions, Live TV, the Videos library, backend
login, an AVPlayer engine, an iPhone app (section 11). Bonjour discovery of backends was built
in the last milestone (M5-2, SPEC 6.3).

**Fixed decisions:** Swift 6 language mode with strict concurrency; SwiftUI; tvOS 26 deployment
target; macOS 15 for package tests; iOS 26 declared in the package so it stays buildable for
the later iPhone app; Swift Testing (`import Testing`); VLCKit for playback; MIT
licence; no code copied from MythTV.

## 2. Repository layout

```
mythwatch/
  CLAUDE.md  README.md  LICENSE  THIRD_PARTY_NOTICES.md  .gitignore
  docs/                            SPEC.md, BACKEND-V35.md, TASKS.md
  MythwatchKit/                    Swift package, no UI, no VLCKit
    Package.swift
    Sources/
      MythwatchDomain/
      MythwatchBackend/
      MythBackendV35/
      MythwatchPlayback/
      MythwatchFeatures/
      MythwatchDemo/               the built-in demo (§4 "Built-in backend"); in Release builds
      MythwatchTestSupport/
    Tests/
      MythwatchDomainTests/  MythwatchBackendTests/  MythBackendV35Tests/
      MythwatchPlaybackTests/  MythwatchFeaturesTests/  MythwatchDemoTests/
      MythBackendV35Tests/Fixtures/     captured, sanitised JSON
  Mythwatch/                       the apps (tvOS, and iPhone / iPad from M6; §11)
    Mythwatch.xcodeproj            schemes Mythwatch (tvOS) and MythwatchPhone (iOS)
    Info.plist  MythwatchPhone-Info.plist
    Common/                        in both app targets: App/Composition.swift (composition root),
                                   Player/VLCPlayerEngine.swift, Player/NowPlaying.swift,
                                   Labels.swift, ArtworkImage.swift, DeleteChoices.swift,
                                   WatchMark.swift, AboutInfo.swift
    Mythwatch/                     tvOS SwiftUI views, Assets.xcassets (app icon and Top Shelf
                                   images; Medusa artwork)
    MythwatchUITests/
    MythwatchPhone/                iPhone / iPad SwiftUI views and assets
    MythwatchPhoneUITests/
  Tools/capture-fixtures.sh  Tools/check-deps.sh
```

### Target dependency rule (declared in `Package.swift`, enforced by `Tools/check-deps.sh`)

`Package.swift` declares these dependencies but does not enforce them on its own: in a debug
build SwiftPM (seen on Swift 6.4.2) lets a target import any module that is already built and
only prints a "missing a dependency" warning. `Tools/check-deps.sh` scans the imports and fails
on any that the table does not allow, in the package and in the app target (the app's UI tests
may import none of our modules). Run it with `swift test`; keep its table identical to this one.

| Target | May depend on |
| --- | --- |
| `MythwatchDomain` | nothing (Foundation only) |
| `MythwatchBackend` | `MythwatchDomain` |
| `MythBackendV35` | `MythwatchBackend`, `MythwatchDomain` |
| `MythwatchPlayback` | `MythwatchDomain` |
| `MythwatchFeatures` | `MythwatchDomain`, `MythwatchBackend`, `MythwatchPlayback` |
| `MythwatchDemo` | `MythwatchDomain`, `MythwatchBackend` |
| `MythwatchTestSupport` | all of the above except `MythBackendV35` and `MythwatchDemo` |
| App targets (tvOS and iOS, and `Common/`) | `MythwatchFeatures` and the layers under it (`MythwatchDomain`, `MythwatchBackend`, `MythwatchPlayback`) for their types; `MythBackendV35` and `MythwatchDemo` in `App/Composition.swift` only (registration); `MythwatchTestSupport` in `App/Composition.swift` only, inside `#if DEBUG`, and linked into Debug builds only (§7 "UI tests"); VLCKit in `VLCPlayerEngine.swift` only |

Each test target depends on the target it tests and may also depend on `MythwatchTestSupport`
(and through it on the targets that one may use). `MythwatchTestSupport` has no test target of
its own: tests of the fakes live in the test target of the layer the fake stands in for (for
example `FixtureTransport` is tested in `MythwatchBackendTests`).

`MythwatchFeatures` must not import `MythBackendV35`. Only the app's composition root names it.
No target other than `MythBackendV35` may contain a v35 endpoint path or JSON key. The one
exception is `BackendProbe`'s two version-neutral calls (§5), which run before the version is known.

## 3. Domain (`MythwatchDomain`)

All types are `Sendable` value types, `Hashable` where sensible. Time offsets use `Duration`.
Wall-clock instants use `Date`.

```swift
public struct RecordingID: Hashable, Sendable { public let rawValue: Int }

public enum ProgramKind: Sendable { case series, movie, tvShow, sports, unknown }

public struct RecordingFlags: OptionSet, Sendable, Hashable {
    static let watched, hasBookmark, hasResumePosition, commercialsFlagged, hasCutList,
               recordingInProgress, deletePending, damaged
}

public struct CalendarDay: Hashable, Sendable, Comparable {   // original air date
    public let year: Int, month: Int, day: Int
    public init?(year: Int, month: Int, day: Int)   // nil unless the date exists (year 1...9999)
    public init?(parsing text: String)              // exactly "yyyy-MM-dd", ASCII digits; nil for empty,
                                                    // garbage and impossible dates ("2025-02-30", "2025-13-01")
}

public struct ChannelSummary: Hashable, Sendable { number: String, callSign: String, name: String }

public enum ArtworkKind: Sendable { case poster, fanart, banner }
public struct ArtworkReference: Hashable, Sendable { kind: ArtworkKind; locator: String }  // opaque to everyone but the adapter

public struct VideoTraits: Hashable, Sendable { isHD: Bool; isWidescreen: Bool; verticalResolution: Int? }

public struct Recording: Identifiable, Hashable, Sendable {
    id: RecordingID
    title: String
    subtitle: String?            // nil when empty
    synopsis: String?            // nil when empty
    kind: ProgramKind
    category: String?
    season: Int?                 // nil when the backend reports 0
    episode: Int?                // nil when the backend reports 0
    originalAirDate: CalendarDay?
    seriesKey: String?           // stable id for "the same show"; nil when the backend has none
    scheduledStart: Date, scheduledEnd: Date
    recordingStart: Date, recordingEnd: Date
    lastModified: Date
    fileSize: Int64
    channel: ChannelSummary?
    recordingGroup: String
    flags: RecordingFlags
    video: VideoTraits
    artwork: [ArtworkReference]
}

public struct TimeRange: Hashable, Sendable {
    public let start: Duration, end: Duration
    public init?(start: Duration, end: Duration)    // nil unless start < end
}
public typealias CommercialBreak = TimeRange
```

### Ports

```swift
public struct RecordingQuery: Sendable { /* v1: no fields; fetches every non-deleted, non-LiveTV recording */ }

public protocol RecordingsService: Sendable {
    func allRecordings() async throws -> [Recording]            // adapter pages internally
    func recording(id: RecordingID) async throws -> Recording   // throws BackendError.notFound; its `recordingInProgress` flag is NOT reliable, read it from allRecordings()
    func setWatched(_ watched: Bool, id: RecordingID) async throws
    func delete(id: RecordingID, allowRerecord: Bool) async throws
}
// `recordingInProgress` (and any other in-use state) is authoritative only from `allRecordings()`.
// A recording fetched singly with `recording(id:)` may come back without it while the list has it,
// on a real v35 backend (docs/BACKEND-V35.md). Code that needs to know whether a recording is
// still being recorded must use the listed value and must not re-fetch it to decide.

public protocol PlaybackStateService: Sendable {
    func resumePosition(for id: RecordingID) async throws -> Duration?   // nil = none
    func setResumePosition(_ position: Duration?, for id: RecordingID) async throws   // nil clears
    func bookmark(for id: RecordingID) async throws -> Duration?
    func setBookmark(_ position: Duration?, for id: RecordingID) async throws
}

public protocol MarkupService: Sendable {
    func commercialBreaks(for id: RecordingID) async throws -> [CommercialBreak]   // sorted, non-overlapping
}

public protocol MediaLocator: Sendable {
    func streamURL(for recording: Recording) -> URL
    func artworkURL(for reference: ArtworkReference, maxWidth: Int) -> URL?
    func previewImageURL(for recording: Recording, maxWidth: Int) -> URL
}

// Reserved. Declare as empty protocols now so BackendAdapter's shape does not change later.
public protocol LiveTVService: Sendable {}
public protocol VideoLibraryService: Sendable {}
```

### Errors

```swift
public enum BackendError: Error, Sendable, Equatable {
    case unreachable(String)          // DNS, refused, no route
    case timedOut
    case http(status: Int, message: String?)
    case malformedResponse(String)    // JSON did not match the expected shape
    case notFound
    case rejected(String)             // backend said no (returned false or a service exception)
    case unsupportedVersion(String)   // raw version string
    case notAuthorized
}
```

Every adapter and transport maps its failures to `BackendError`. Nothing above the adapter ever
sees `URLError` or `DecodingError`.

## 4. The backend seam (`MythwatchBackend`)

```swift
public struct BackendConnection: Hashable, Sendable, Codable { public var baseURL: URL }   // http://host:6544

public struct BackendVersion: Hashable, Sendable, Comparable {
    public let major: Int, minor: Int, raw: String
    public init?(parsing raw: String)   // "v35.0", "v35.0-12-gabcdef", "v37-Pre-676-g5474cf09b0" (minor 0)
}
// ==, hash and < use (major, minor) only; `raw` is kept for diagnostics and does not take part,
// so "v35.0" == "v35.0-12-gabcdef".

public struct BackendCapabilities: OptionSet, Sendable {
    static let recordings, resumePosition, bookmarks, commercialBreaks, deleteRecording,
               liveTV, videoLibrary, login
}

public protocol BackendAdapter: Sendable {
    var version: BackendVersion { get }
    var capabilities: BackendCapabilities { get }
    var recordings: any RecordingsService { get }
    var playbackState: any PlaybackStateService { get }
    var markup: any MarkupService { get }
    var media: any MediaLocator { get }
    var liveTV: (any LiveTVService)? { get }
    var videoLibrary: (any VideoLibraryService)? { get }
}

public protocol BackendAdapterFactory: Sendable {
    var name: String { get }                                   // "MythTV v35 and v36"
    func supports(_ version: BackendVersion) -> Bool
    func makeAdapter(connection: BackendConnection, version: BackendVersion,
                     transport: any HTTPTransport) -> any BackendAdapter
}

public struct AdapterRegistry: Sendable {
    public mutating func register(_ factory: any BackendAdapterFactory)
    public func factory(for version: BackendVersion) throws -> any BackendAdapterFactory
    // first registered factory whose supports() is true; else BackendError.unsupportedVersion(raw)
}

public struct BackendInfo: Sendable, Equatable { version: BackendVersion; hostName: String? }

public struct BackendProbe: Sendable {
    public init(transport: any HTTPTransport)
    public func probe(_ connection: BackendConnection) async throws -> BackendInfo
}

public struct ConnectedBackend: Sendable {
    public let info: BackendInfo; public let adapter: any BackendAdapter
    public let adapterName: String      // the factory's `name`, "MythTV v35 and v36"
}  // public init(info:adapter:adapterName:)

public struct BackendConnector: Sendable {                      // probe + resolve + make
    public init(registry: AdapterRegistry, transport: any HTTPTransport,
                builtIn: (any BuiltInBackend)? = nil)               // builtIn added for the demo
    public func connect(_ connection: BackendConnection) async throws -> ConnectedBackend
    public var builtInConnection: BackendConnection? { get }
    public func isBuiltIn(_ connection: BackendConnection) -> Bool
}

public protocol BuiltInBackend: Sendable {                      // the demo, below
    var connection: BackendConnection { get }; var name: String { get }
    var info: BackendInfo { get }; var adapter: any BackendAdapter { get }
}
```

`connect` returns the probed `BackendInfo` with the adapter (changed in M2-4), so a caller that
needs the host name never probes a second time. It also returns the `name` of the factory that
made the adapter as `adapterName` (added in M2-6), for screens that say what Mythwatch is using. `ConnectedBackend` lives here rather than in
`MythwatchFeatures` because the connector cannot depend on that target; `AppModel` copies it into
a `BackendSession`.

`BackendProbe` is the only version-neutral wire code in the app. It calls `GET /Myth/GetBackendInfo`
with `Accept: application/json` and reads `BackendInfo.Build.Version` using a tolerant decoder
that ignores every other field. `/Myth/GetHostName` is optional: any failure (transport error,
non-2xx, unexpected body) gives `hostName == nil`, never an error. A non-2xx reply to
`GetBackendInfo` throws `.http(status:message: nil)`; an undecodable body, a missing
`Build.Version`, or a version string `BackendVersion` cannot parse throws `.malformedResponse`;
transport errors pass through unchanged. `BackendConnector.connect` lets each step's error
surface unchanged.

### Built-in backend (the demo)

Added for TestFlight review (owner, 2026-12-22): a reviewer has no MythTV backend, so the app
carries one. `BackendConnector` takes at most one `BuiltInBackend`. `connect` with its
`connection` sends nothing and returns its `info`, `adapter` and `name` (as `adapterName`); every
other connection is probed as before. It always returns the same adapter, so changes last until the
app quits; the app makes a new one at each launch, so the demo starts over.

`MythwatchDemo` (Release builds too) holds the one built-in backend, `BuiltInDemo`:
- `BuiltInDemo.connection` is `http://demo.mythwatch.invalid:6544`. `.invalid` never resolves, so
  nothing can reach a real host through it. It is what settings hold while the demo is in use.
- `init(media: DemoMedia, now: Date)`. `DemoMedia` is the bundled clip, its still frames and the
  clip's length; the app passes bundle URLs, tests pass URLs that are never opened. Recordings are
  dated in the weeks before `now`.
- Invented recordings (two series, one over two seasons; a film; a show without seasons; watched,
  part-watched, commercial breaks), each as long as the clip, with every position and break inside
  it. The film resumes inside a break, so resuming it shows a skip at once. Synopses credit the clip.
- `streamURL` is the clip and `previewImageURL` one of the stills (file URLs); there is no artwork.
  Writes (watched, positions, bookmarks, delete) change an in-memory store; delete removes the
  recording. Unknown ids throw `.notFound`.
- It passes the conformance suite (§9.1) except `mediaURLsAreUnderBaseURL`, which cannot hold for
  file URLs.

### HTTP transport

```swift
public struct HTTPRequest: Sendable, Equatable {
    public enum Method: String, Sendable { case get = "GET", post = "POST" }
    var method: Method; var url: URL; var headers: [String: String]; var body: Data?
}
public struct HTTPResponse: Sendable { var status: Int; var headers: [String: String]; var body: Data }

public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse   // throws BackendError only
}
public protocol RequestAuthorizer: Sendable {                  // hook for LoginUser on newer backends
    func authorize(_ request: HTTPRequest) async throws -> HTTPRequest
}
```

```swift
public struct URLSessionTransport: HTTPTransport {
    public static let requestTimeout: TimeInterval        // 10
    public init(configuration: URLSessionConfiguration = .default,
                authorizer: (any RequestAuthorizer)? = nil)
}
```

`URLSessionTransport` (in `MythwatchBackend`): 10 s request timeout, follows redirects, returns
non-2xx responses as values (the adapter decides what they mean). Accepts an optional
`RequestAuthorizer`; v35 passes none. The initialiser copies `configuration` (tests inject an
ephemeral one with a stub `URLProtocol`) and sets its request timeout to 10 s. The authorizer is
applied to each request before sending. It throws `BackendError` only, mapped as follows:

| Failure | Result |
| --- | --- |
| `URLError.timedOut` | `.timedOut` |
| `badServerResponse`, `cannotParseResponse`, `cannotDecodeRawData`, `cannotDecodeContentData`, `zeroByteResource`, `httpTooManyRedirects`, `redirectToNonExistentLocation`, `dataLengthExceedsMaximum` | `.malformedResponse(description)` |
| every other `URLError` (refused, DNS, offline, lost connection, roaming, TLS, bad URL, cancelled, unknown) | `.unreachable(description)` |
| a reply that is not an HTTP response | `.malformedResponse` |
| any non-`URLError` failure from the session | `.unreachable(description)` |
| authorizer throws a `BackendError` | passed through unchanged, nothing is sent |
| authorizer throws a `URLError` | mapped by the rows above |
| authorizer throws anything else | `.notAuthorized` |

### Adding a backend version (the procedure the seam exists for)

The full recipe, with the checks and the live-backend rules, is `docs/ADDING-A-BACKEND-VERSION.md`.
In short:

1. Diff the new version's services API against v35; if nothing the adapter uses changed, widen
   `V35AdapterFactory.supports` instead of adding a target.
2. Write `docs/BACKEND-VNN.md` (the wire contract) first.
3. Add target `MythBackendVNN` depending on `MythwatchBackend` and `MythwatchDomain`, and update
   §2 and `Tools/check-deps.sh`.
4. Capture and sanitise fixtures with `Tools/capture-fixtures.sh` (GET only).
5. Implement `BackendAdapterFactory` and the ports, tests first. Copy from the nearest version; do
   not share DTOs between version targets until three versions exist.
6. Make the shared conformance suite (section 9) pass for the new adapter.
7. Register the factory in the composition root and add the product to both app targets.

## 5. Playback (`MythwatchPlayback`)

Nothing in this target does I/O of its own. The engine and the session are `@MainActor`; the plain
value types (`PlayerSnapshot`, `MediaTrack`, `StartPoint` and everything in §5.1) are nonisolated
`Sendable` values.

```swift
public enum PlayerStatus: Sendable, Equatable { case idle, loading, playing, paused, buffering, ended, failed(String) }

public struct PlayerSnapshot: Sendable, Equatable {
    var status: PlayerStatus; var position: Duration; var duration: Duration?; var rate: Double
}
public struct MediaTrack: Identifiable, Sendable, Hashable { id: Int; name: String; language: String? }

@MainActor public protocol PlayerEngine: AnyObject {
    var snapshot: PlayerSnapshot { get }
    var snapshots: AsyncStream<PlayerSnapshot> { get }   // emits on every change; position about every 250 ms while playing
    func load(url: URL, startAt: Duration?)
    func play()
    func pause()
    func seek(to position: Duration)
    func stop()
    var audioTracks: [MediaTrack] { get }
    var subtitleTracks: [MediaTrack] { get }
    var selectedAudioTrack: MediaTrack.ID? { get set }
    var selectedSubtitleTrack: MediaTrack.ID? { get set }   // nil = off
}
```

Time is injected as `now: @MainActor () -> ContinuousClock.Instant`. No timers: all periodic work
is driven by engine snapshots, so tests advance time by feeding snapshots and moving a fake clock.

**Engine rules** (what every `PlayerEngine` promises; measured against VLCKit in `docs/VLCKIT.md`
§7 and binding on `VLCPlayerEngine`). `FakePlayerEngine` with `automaticResponses` already
behaves this way:

- **Rate.** While playing, a position arrives about every 250 ms (VLC: median 256 ms, up to about
  330 ms). Nothing arrives while paused. Status-only noise from the player (VLC sends hundreds of
  "buffering" events a minute while playing) is not passed on: `.buffering` is reported only
  when playback has actually stalled.
- **Start.** After `load(url:startAt:)` the engine reports `.loading` at `startAt ?? 0` until the
  player reports its first real position, and never reports any other position before then
  (VLC reads 0 for about a second after it says it is playing).
- **Seek.** `seek(to:)` emits a snapshot at the target at once, also while paused. Later
  positions come from the player.
- **End.** `.ended` carries position = duration when the duration is known. A recording still
  being written is not ended when the player reaches the size it saw on opening: the engine
  checks the current size (a 1-byte range GET) and, if the file has grown, reopens at the
  last position without reporting `.ended` (VLC reads the size once; `docs/VLCKIT.md` §10).
- **Failure.** A player error becomes `.failed(message)`. So does reaching the end before any
  position was ever reported: VLC "plays" a backend 404 page to its end.
- **Stream.** `snapshots` finishes only when the engine is deallocated. One engine serves one
  playback.

**`PlayerEventMachine`** (M3-3). The engine rules as a pure `Sendable` struct in
`MythwatchPlayback`, so they are unit-tested without a player. `VLCPlayerEngine` feeds it inputs
and does what it says; it decides nothing itself.

```swift
public struct PlayerEventMachine: Sendable {
    public enum Input { case load(startAt: Duration?), seekRequested(Duration), stopRequested,
        playerPlaying, playerPaused, playerBuffering(isPlaying: Bool), playerPosition(Duration, duration: Duration?),
        playerEnded, playerError, playerStopped, openedSize(Int64?), currentSize(Int64?) }
    public enum Command { case measureOpenedSize, checkCurrentSize, reopen(at: Duration) }
    public var snapshot: PlayerSnapshot { get }
    public mutating func handle(_ input: Input) -> Output      // Output: emit: Bool, commands: [Command]
    public static func tracks(names: [String], ids: [Int]) -> [MediaTrack]
}
```

- `load` resets everything, emits `.loading` at `startAt ?? 0` (no duration, rate 0) and asks for
  the file's size (`measureOpenedSize`; the engine answers with `openedSize`).
- Until the first position: `playerPlaying` and buffering change nothing; `playerPaused` gives
  `.paused` at the held position; a seek moves the held position. The first `playerPosition` gives
  `.playing`, rate 1 (or stays `.paused`) with the duration (zero or nil = unknown, never 0).
- Every position is emitted. Buffering with `isPlaying == true` is noise; with `false` while
  `.playing` it is one `.buffering` (rate 0), ended by `playerPlaying` or the next position.
  `playerPlaying` after a pause gives `.playing`. A position that arrives while `.paused` updates
  the position only.
- `seekRequested` emits the target at once with the status unchanged (ignored before `load`,
  after the end, after a failure or `stop`). `stopRequested` gives `.idle` at 0, duration kept;
  every later player event is ignored. `playerStopped` is always ignored.
- `playerEnded` before any position since `load` is `.failed` (the 404 rule). Otherwise nothing is
  emitted and the engine is told `checkCurrentSize`. The answer: bigger than the opened size →
  `.buffering` and `reopen(at:)` the last position (the new size becomes the opened size, and VLC's
  0 is again held back until the first position); not bigger, or the opened size unknown → `.ended`
  at the duration (else the last position), rate 0; unknown (the check failed) → `.failed`, so a
  show still recording is never taken as finished. An end right after a reopen checks again.
- `playerError` is `.failed` with a fixed internal message (VLCKit 3 gives no reason).
- `tracks` drops negative ids ("Disable") and turns "Track 1 - [English]" into name and language
  "English"; other names are kept with no language.

### 5.1 `CommercialSkipper`

A value type holding state; every method returns effects and performs none. Time arrives only as
`now` arguments.

```swift
public enum CommercialSkipMode: String, Sendable, CaseIterable, Codable { case auto, prompt, off }

public struct CommercialSkipConfig: Sendable, Equatable {
    var mode: CommercialSkipMode = .auto
    var landBeforeEnd: Duration = .seconds(1)       // land this long before the break ends
    var quietPeriod: Duration = .seconds(3)         // no automatic action this soon after a user seek, a skip or an undo
    var endGuard: Duration = .seconds(10)           // never skip to within this of the end of the file
    var undoWindow: Duration = .seconds(8)
    var undoRewind: Duration = .seconds(2)
}   // public init with every parameter defaulted as above

public enum SkipEffect: Sendable, Equatable {
    case seek(to: Duration)
    case showSkipped(skipped: Duration, undoUntil: ContinuousClock.Instant)   // banner with "Go back"
    case hideSkipped
    case offerSkip(CommercialBreak)                // prompt mode: show the Skip button
    case withdrawOffer
}

public struct CommercialSkipper: Sendable, Equatable {
    public init(breaks: [CommercialBreak], config: CommercialSkipConfig)   // normalises `breaks`
    public let breaks: [CommercialBreak]                 // normalised; for the scrubber, in every mode
    public private(set) var config: CommercialSkipConfig
    public mutating func setMode(_ mode: CommercialSkipMode) -> [SkipEffect]   // R11
    public mutating func tick(position: Duration, duration: Duration?, now: ContinuousClock.Instant) -> [SkipEffect]
    public mutating func userSeeked(to position: Duration, now: ContinuousClock.Instant) -> [SkipEffect]
    public mutating func acceptOffer(position: Duration, now: ContinuousClock.Instant) -> [SkipEffect]
    public mutating func undo(now: ContinuousClock.Instant) -> [SkipEffect]
    public static func normalise(_ breaks: [CommercialBreak]) -> [CommercialBreak]   // sort, drop empty, merge overlapping and touching
}
```

`normalise` has the same contract as `V35MarkupService`'s private copy (BACKEND-V35.md, "Commercial
breaks"): sort by start (then end), merge ranges that overlap **or touch** (`next.start <=
last.end`), drop empty ranges (`TimeRange` cannot hold one, so there is nothing to drop in
practice). Keep the two identical.

**Effect order.** Inside one returned array: at most one `.seek` first; then removals
(`.withdrawOffer` before `.hideSkipped`); then additions (`.offerSkip`, `.showSkipped`). So a skip
is `[.seek, .showSkipped]`, an accepted offer `[.seek, .withdrawOffer, .showSkipped]`, an undo
`[.seek, .withdrawOffer?, .hideSkipped]`. A `.showSkipped` replaces any banner showing; no
`.hideSkipped` comes before it.

**Terms.** A break's *landing point* is `max(start, end - landBeforeEnd)`; its *skippable part* is
`[start, landing point)`. A break is *guarded* on a tick when that tick's `duration` is known and
`end + endGuard > duration`. *Idempotence:* a second `tick` with the same position and `now` emits
nothing the first did not already emit (state moves on with every effect).

Rules (derived from mythfrontend's `CommBreakMap`, restated in time instead of frames):

- **R1 Armed break.** The skipper keeps the index of the *armed* break: the first break whose
  `start` is at or after the current position. It is set at init (position 0), and recomputed by
  `userSeeked`. *Refinements:* a break starting exactly at the position is armed (so a break at 0
  is skipped on the first tick, and a seek landing exactly on a start arms that break). Suppressed
  breaks (R8) are passed over. A `tick` whose position is lower than the previous tick's, with no
  `userSeeked` in between (the engine corrected itself or restarted), re-arms the first break
  starting at or after the new position **only if that is earlier than the break already armed**;
  it never moves the armed break later, so backwards jitter inside an armed break does not disarm
  it. No threshold. It starts no quiet period.
- **R2 Auto trigger.** In `.auto`, `tick` fires when `position >= armed.start` and
  `position < armed.end`. It emits `.seek(to: max(armed.start, armed.end - landBeforeEnd))` and
  `.showSkipped`, then arms the next break. *Refinements:* it fires on the first tick whose
  position is in the armed break's skippable part, however far past the start (a tick that steps
  over the start fires). It never seeks backwards or to where the position already is: if the
  position is at or past the landing point (including every break shorter than `landBeforeEnd`,
  whose landing point is its start), nothing is emitted and the break plays; R6 later passes it.
  `skipped` is the distance actually jumped, `landing point - position`. `undoUntil` is
  `now + undoWindow`. The *skip origin* used by R7 is the position of the tick that fired.
  *Chaining (owner decision, 2026-11-15).* A skip (here, or an accepted offer, R9) does not stop
  at the first break if the quiet period it starts (R4) would let a following break play. Let
  `i` be the break the skip is for and `L = landing(i)`. Walk the breaks after `i` in order; stop
  at the first break `k` that is suppressed (R8), guarded (R5, with this tick's `duration`; for
  `acceptOffer`, the most recent tick's), or has `start(k) >= L + quietPeriod`. Otherwise, if `k`
  has a skippable part, set `L = landing(k)` and make `k` the last break of the chain; a break
  with no skippable part (shorter than `landBeforeEnd`) is never a landing point and leaves `L`
  as it is, so it is jumped over only if a later break is chained, and otherwise plays. Then go
  on to the next break. The skip seeks once, to the final `L`, with one banner. Why `<`: the
  skipper assumes playback resumes at `L` at 1x (it does not see the engine's `rate`), so break
  `k` would be entered `start(k) - L` after the skip, and the quiet period covers `now < skip +
  quietPeriod`; a break entered exactly when it ends is skipped on entry and needs no chaining.
  The *chain* is break `i` through the last chained break, including any short breaks between.
  `skipped` is `final L - origin`; the banner's undo (R7) returns to `origin - undoRewind` and
  suppresses every break of the chain, so all of them then play. The armed break afterwards is
  the first armable break after the chain. Only the last chained break's landing tail
  (`landBeforeEnd`) plays. A position reported inside any chained break shortly after the skip
  (stale engine positions, ticks repeated or going backwards) causes no new skip or offer, as for
  the skipped break itself: during the quiet period nothing acts, and R6 passes the chained
  breaks once the position reaches the landing point. The price: the programme in the gaps
  between chained breaks is skipped too; each such gap is shorter than `quietPeriod` (under
  `quietPeriod - landBeforeEnd`, 2 s by default, after a break at least `landBeforeEnd` long), and
  a gap of `quietPeriod` or more is never crossed. The one case chaining does not cover: a
  suppressed break ends the chain, so a non-suppressed break just after it (possible only when it
  was guarded when the suppressed break's skip was undone, and the recording has since grown) is
  entered during the quiet period and plays until the quiet period ends, then is skipped (R4).
- **R3 Seeking into a break does not skip it.** Because R1 arms the first break starting at or
  after the new position, a break the user lands inside is never armed. It plays. In prompt mode it
  is not offered.
- **R4 Quiet period.** `tick` takes no automatic action within `quietPeriod` of the last
  `userSeeked` or the last skip. When the quiet period ends, R2 applies only if the armed break
  still qualifies. *Refinements:* a quiet period is started by `userSeeked`, an automatic skip, an
  accepted offer and an undo; not by a mode change. It covers `now < start + quietPeriod`. R6 still
  runs during it (it emits nothing). "Still qualifies" means the position is in the armed break's
  skippable part and the break is not guarded; a break passed during the quiet period was
  already passed over by R6, and one whose landing point was reached is not skipped. A break that
  playback would enter during the quiet period started by a skip is not left to play: R2's
  chaining jumps over it in the same skip (this settles the question M4-1 raised). A break entered
  during the quiet period started by a `userSeeked` or an undo plays until it ends, as above.
- **R5 End guard.** If `duration` is known and `armed.end + endGuard > duration`, do not skip
  that break; arm the next one (there will be none). *Refinement:* evaluated on every tick with that
  tick's `duration`. A guarded break stays armed but is neither skipped nor offered, so if a
  recording still in progress grows enough, a later tick may skip it. `nil` duration means no
  guard. An offer showing for a break that becomes guarded is withdrawn.
- **R6 Passed breaks.** If `position >= armed.end` (playback jumped past it without a seek
  notification), arm the next break without emitting anything. *Refinement:* repeated until the
  armed break ends after the position, so a jump past several breaks arms the first not yet ended;
  if the position is in that one's skippable part, R2 (or R9) applies to it in the same tick.
- **R7 Undo.** `undo` within `undoWindow` of a skip emits `.seek(to: max(0, skipOrigin - undoRewind))`
  and `.hideSkipped`, marks that break (every break of a chained skip, R2) *suppressed* for the
  life of the skipper, and starts a quiet period. After the window, `tick` emits `.hideSkipped` once and `undo` does nothing.
  *Refinements:* "within" is `now < undoUntil`; the first tick with `now >= undoUntil` hides the
  banner. `undo` re-arms from the target as R1 does, so if the target lies inside an earlier break
  that break plays (R3). Only the most recent skip can be undone: a second skip during the first's
  window replaces the banner, and undo undoes only the second. `userSeeked` during the window
  hides the banner (`.hideSkipped`) and ends the window: an undo would jump back over the viewer's
  own seek. `undo` with no banner showing returns `[]`.
- **R8 Suppressed breaks** are never armed again, in any mode.
- **R9 Prompt mode.** `tick` emits `.offerSkip(break)` once when the position enters an armed
  break and `.withdrawOffer` once when it leaves. `acceptOffer` behaves like R2's skip, including
  the banner and undo. R3, R5 and R8 apply; R4 does not delay the offer. *Refinements:* "inside"
  means the skippable part: the offer is withdrawn when the position reaches the landing point
  (nothing is left to skip), passes the end, goes back before the start, when the break becomes
  guarded, on `userSeeked` (always, including a seek within the break, which then plays per R3), on
  `undo`, and on a mode change. `acceptOffer` with no offer showing returns `[]`; with an offer
  showing but the position at or past the landing point it returns `[.withdrawOffer]`. An accepted
  offer starts a quiet period (which delays nothing in prompt mode), and chains as R2 does: the
  offer named only the first break, but one press of Skip lands after the whole back-to-back group
  (the viewer asked to get out of the adverts; the banner shows the full distance and its undo
  returns them before the group).
- **R10 Off.** No effects, ever. Breaks are still exposed for the scrubber. *Refinement:* `tick`,
  `userSeeked`, `acceptOffer` and `undo` return `[]`. Tidying up on the way into `.off` is done by
  `setMode` (R11).
- **R11 Mode change mid-playback** takes effect on the next `tick`, re-arming from the current
  position. *Refinements:* the mode changes through `setMode(_:)`, which returns at once the
  effects that remove what the new mode would not show: `.withdrawOffer` if an offer is showing
  (any change away from prompt), and `.hideSkipped` if a banner is showing and the new mode is
  `.off` (its undo would do nothing). Between auto and prompt the banner and its undo stay. The
  next tick re-arms per R1 from its position, so a break the position is already inside plays
  (auto → prompt inside a break: no offer; prompt with an offer → auto: the offer goes and the
  break plays; off → auto inside a break: it plays and the next one is skipped). A mode change
  starts no quiet period. Setting the current mode returns `[]` and changes nothing.

### 5.2 `PlaybackSession`

```swift
public struct PlaybackSettings: Sendable, Equatable {   // public memberwise init, every parameter defaulted
    var commercialSkip: CommercialSkipConfig = .init()
    var skipForward: Duration = .seconds(30)
    var skipBackward: Duration = .seconds(10)
    var saveInterval: Duration = .seconds(30)
    var watchedFraction: Double = 0.95
    var minimumResumePosition: Duration = .seconds(10)
}

public enum StartPoint: Sendable, Equatable { case beginning, resume, bookmark }

/// Built from `SkipEffect`: `.showSkipped(skipped:undoUntil:)` gives `.skipped`, `.offerSkip(break)` gives `.offer`.
public enum SkipBanner: Sendable, Equatable {
    case skipped(Duration, undoUntil: ContinuousClock.Instant)   // distance jumped; the undo is offered until then
    case offer(CommercialBreak)                                  // prompt mode: the break the Skip button is for
}

@MainActor @Observable public final class PlaybackSession {
    public init(recording: Recording, start: StartPoint, engine: any PlayerEngine,
                state: any PlaybackStateService, markup: any MarkupService,
                recordings: any RecordingsService, media: any MediaLocator,
                settings: PlaybackSettings, now: @escaping @MainActor () -> ContinuousClock.Instant)

    public private(set) var snapshot: PlayerSnapshot
    public private(set) var breaks: [CommercialBreak]          // for the scrubber
    public private(set) var banner: SkipBanner?                // .skipped(_, undoUntil:) or .offer(_)
    public private(set) var problem: String?                   // non-fatal, e.g. "Couldn't save position"

    public func start() async          // loads breaks and start position, then loads the engine and plays
    public func togglePlayPause()
    public func skipForward(); public func skipBackward()
    public func skip(by offset: Duration)   // M3-4: a remote command's own interval; negative = back
    public func seek(to: Duration)     // user scrub commit
    public func undoCommercialSkip(); public func acceptSkipOffer()
    public func setBookmarkHere() async
    // M3-4, "Screen access" below:
    public let engine: any PlayerEngine
    public var audioTracks: [MediaTrack] { get }; public var subtitleTracks: [MediaTrack] { get }
    public var selectedAudioTrack: MediaTrack.ID? { get }; public var selectedSubtitleTrack: MediaTrack.ID? { get }
    public func selectAudioTrack(_ id: MediaTrack.ID?); public func selectSubtitleTrack(_ id: MediaTrack.ID?)
    public func finish() async -> PlaybackOutcome   // called when the player screen closes or playback ends
}

public struct PlaybackOutcome: Sendable, Equatable { var position: Duration; var reachedEnd: Bool; var markedWatched: Bool }
```

Behaviour:

- **Settings.** `PlaybackSettings` is derived from `AppSettings` by `AppSettings.playbackSettings`
  in `MythwatchFeatures` (which `MythwatchPlayback` cannot import): `commercialSkip` is
  `CommercialSkipConfig(mode: commercialSkipMode)`, `skipForward` / `skipBackward` are the
  `skipForwardSeconds` / `skipBackwardSeconds` in seconds, and every other field keeps its default.
  `deinterlace` is an engine concern and is not part of `PlaybackSettings`.
- **Start.** Fetch commercial breaks and, for `.resume` / `.bookmark`, the stored position, in
  parallel. A failure to fetch either is not fatal: a failed position fetch plays from the
  beginning, failed breaks play with no breaks (a position that was fetched is still used), and
  either sets `problem`. Then `engine.load(url:startAt:)` and `play()`.
- **Position saving.** Save the resume position when `saveInterval` of clock time has passed
  since the last save while playing, on every transition to paused, and in `finish()`. Never save
  a position below `minimumResumePosition`. Saves are fire-and-forget; a failed save sets
  `problem` and never interrupts playback. At most one save in flight; a newer position replaces
  a queued one.
- **Watched.** In `finish()`, if `duration` is known and `position >= duration * watchedFraction`,
  or the engine reported `.ended`: call `setWatched(true)` and clear the resume position (`nil`).
  Otherwise save the position.
- **Seeking.** `skipForward`, `skipBackward` and `seek` clamp to `0...duration`, call
  `engine.seek`, and call `skipper.userSeeked`.
- **Commercials.** Every engine snapshot goes to `skipper.tick`; effects are applied to the
  engine and to `banner`.
- **Failure.** `.failed` from the engine surfaces as `snapshot.status`; the view shows the error
  with Retry and Close.

*Refinements* (M3-2; commercials M4-2):

- **Start.** `start()` fetches the breaks and the stored position (`resumePosition` for
  `.resume`, `bookmark` for `.bookmark`, nothing for `.beginning`) concurrently, then calls
  `engine.load(url: media.streamURL(for:), startAt:)` and `play()` and returns; it does not wait
  for playback. `startAt` is nil for "from the beginning": `.beginning`, nothing stored, a stored
  value of zero or less, or a failed fetch. `breaks` is set from the fetch, normalised as
  `CommercialSkipper.normalise` does, and is `[]` when it failed. A second `start()` waits for the
  first and does nothing more; `start()` after `finish()` does nothing. `start()` begins the one
  task that reads `engine.snapshots` (read once) for the session's life.
- **`problem`** holds the newest non-fatal problem as one of these fixed strings (internal
  `SessionLabels`; an error's text is never shown):
  "Couldn't load the commercial breaks." /
  "Couldn't load your resume point, so this is playing from the beginning." /
  "Couldn't load the bookmark, so this is playing from the beginning." /
  "Couldn't load your resume point or the commercial breaks, so this is playing from the beginning." /
  "Couldn't load the bookmark or the commercial breaks, so this is playing from the beginning." /
  "Couldn't save your place." (a position save or the clear in `finish()`) /
  "Couldn't set the bookmark." / "Couldn't mark this recording as watched."
  A newer problem replaces an older one. A problem is cleared when the same kind of operation
  next succeeds (a position save, a bookmark, a watched write); a start problem stays.
- **Snapshots** are handled in one place, in order: settle a pending seek, note the trusted
  position, count playing time, `skipper.tick` and its effects (see **Commercials** below),
  decide a save, and on `.ended` finish. Positions are *trusted* only in `.playing`, `.paused`, `.buffering` and
  `.ended`; `.loading`, `.idle` and `.failed` may report 0 or stale values.
- **Save interval.** Only clock time (the injected `now`) between a `.playing` snapshot and the
  next snapshot counts; time paused, buffering or loading does not. When the count reaches
  `saveInterval` on a `.playing` snapshot, the viewer's position is saved and the count restarts.
  The count restarts only when a save is actually sent or queued, so a pause that saved nothing
  (below the minimum) does not restart it, and at most `saveInterval` of playing time can pass
  without a save once the position is past the minimum. An overdue save that the minimum held
  back is sent on the first `.playing` snapshot at or past the minimum.
- **Other saves.** A save is also requested on every transition to `.paused` and on the
  transition to `.failed` (the place is kept when the stream drops; the last trusted position is
  saved, not the failed snapshot's). There is no automatic retry after `.failed`.
- **Never below the minimum.** No save of a position below `minimumResumePosition` (interval,
  pause, failure or `finish()`). Nothing is written then: a stored position is left alone, not
  cleared.
- **Same value.** A save of the value the backend will hold once pending saves land (the queued
  one, else the one in flight, else the last one this session stored successfully) is skipped. A
  failed save does not count as stored, so the same value is sent again next time.
- **Queue.** Saves are fire-and-forget: snapshot handling never waits for one. At most one is in
  flight. A save requested meanwhile is queued, replacing any queued one, and is sent when the
  one in flight ends, whether it succeeded or failed. A failed save sets `problem`; playback goes
  on and the next save is attempted as usual.
- **Seeks.** `skipForward` / `skipBackward` add or subtract `settings.skipForward` /
  `skipBackward` from the *seek base*: the target of a seek the engine has not reached yet, else
  `engine.snapshot.position`. So rapid skips add up even before the engine reports the new
  position. Targets are clamped to `0...duration` when the duration is known and above zero,
  else at 0 only. A seek is *pending* until a snapshot reports a position within 2 s of the
  target, `.ended` arrives, or 3 s of clock time pass (`seekSettleTolerance` /
  `seekSettleTime`); while pending, the target is the viewer's position for saves, the bookmark
  and `finish()`, so a stale pre-seek position is never saved. Seeks before `start()` has loaded
  the engine, or after `finish()`, do nothing. Each then calls `skipper.userSeeked` with the
  clamped target.
- **`togglePlayPause`** reads `engine.snapshot.status`: `.playing`, `.loading` and `.buffering`
  pause; `.paused` plays; `.idle`, `.ended` and `.failed` do nothing. A pause the session asks
  for is saved when the engine reports it.
- **`setBookmarkHere`** writes the viewer's position (pending seek target, else the engine's
  current trusted position) with `setBookmark`, and awaits it. Nothing is written without a
  position.
- **Finish.** `finish()` does its work once; every call, concurrent or later, returns the same
  outcome. In order: take the final state (position as for the bookmark; `reachedEnd` when
  `.ended` was reported; watched when `reachedEnd`, or the duration is known and above zero and
  `position >= duration * watchedFraction`); stop reading snapshots and drop any queued save;
  `engine.stop()`; wait for the save in flight; then, awaited: if watched, `setWatched(true)` and,
  only if that succeeded, `setResumePosition(nil)`; otherwise (below the threshold, or the watched
  write failed) save the final position unless it is below the minimum or already stored. So the
  last write the backend sees is always the finish decision. `markedWatched` is true only when
  `setWatched` succeeded. Failed writes set `problem` and the outcome is still returned. After
  `finish()` no snapshot, control or save reaches the engine or the backend.
- **`.ended`** makes the session finish itself (the watched write does not wait for the view);
  the view's later `finish()` returns that outcome.
- **Before the engine reports.** `finish()` before `start()`, or while `start()` is fetching,
  writes nothing, never loads the engine, and returns position 0, not watched. After `start()`
  but before any trusted position, it stops the engine, writes nothing, and returns the start
  position.
- **Commercials** (M4-2).
  - *The skipper* is made in `start()` when the fetches are over, from the fetched breaks (none
    when the fetch failed) and `settings.commercialSkip`, so the mode is the one in the settings
    then. The session has no way to change the mode mid-playback: §7 puts the mode in Settings,
    not on the player screen. (`CommercialSkipper.setMode`, R11, is there for the day a
    player-screen control is wanted: a new session method applying its effects as below.)
    `breaks` is `skipper.breaks`, in every mode.
  - *Effects* from `tick`, `userSeeked`, `undo` and `acceptOffer` are applied by one private
    method, in the order returned: `.seek` is an engine seek that is pending like a user's
    (below); `.showSkipped` sets `banner = .skipped`, `.offerSkip` sets `banner = .offer`;
    `.hideSkipped` and `.withdrawOffer` clear `banner` only when it is of that kind. One banner
    at a time, the newer replacing the older: an accepted offer ends on the skipped banner, an
    undo on none, a second skip replaces the first banner, and in prompt mode an offer for a
    following break that starts during a skipped banner's undo window replaces that banner (its
    later `.hideSkipped` leaves the offer alone; its undo is no longer on screen).
  - *Ticks* happen in `handle(_:)` after the playing time is counted and before the save
    decision, on `.playing` and `.buffering` snapshots only, with the viewer's position (a
    pending seek's target, else the snapshot's position), the snapshot's duration and `now`.
    Why the viewer's position: an engine may report pre-seek positions for a moment after any
    seek. Fed to the skipper, a stale position before a break the viewer has just skipped into
    re-arms that break (R1's backwards rule) and it is skipped when the engine arrives, breaking
    R3; in prompt mode a stale report back across the start of a break just skipped re-offers
    it. The target hides those. Once the seek settles (2 s / 3 s, above) the engine's position
    is used again, so an engine that lags more than 3 s can still cause them. Not `.paused`: a
    paused picture never jumps; a break the engine first reports being inside while paused is
    skipped on the next `.playing` snapshot, and the undo window starts then. Not `.ended`: the
    session finishes on it. Not `.idle`, `.loading` or `.failed`: untrusted (a loading engine
    reporting 0 while resuming at 20 minutes must not skip a break at 0).
  - *Automatic seeks* (a skip, an accepted offer, an undo) set the pending seek as the viewer's
    seeks do, so saves, the bookmark, `finish()` and the base of `skipForward` / `skipBackward`
    use the target while the engine catches up. They never call `userSeeked` (only
    `skipForward`, `skipBackward` and `seek(to:)` do): that would hide the banner the skipper
    has just shown and end its undo.
  - *Saves around a skip.* Because the tick comes before the save decision, a save due on the
    snapshot that skips stores the landing point. A pause or interval save just after a skip
    stores the landing point even while the engine still reports the break; after an undo the
    next save is the undo target.
  - *Start position.* Resuming (`.resume`) inside a break skips it on the first tick, with the
    banner and its undo: the stored place is where playback last stopped (an interval or pause
    save during the adverts), not a place the viewer chose. Starting at a bookmark inside a
    break plays it: the session calls `userSeeked(to: bookmark)` before the first tick, as if
    the viewer had scrubbed there (R3); this also starts a quiet period.
  - *`undoCommercialSkip()` / `acceptSkipOffer()`* do nothing unless the session is active
    (before `start()` has loaded the engine, or after `finish()`). `acceptSkipOffer()` skips from
    the viewer's position, taken as for the bookmark. `undoCommercialSkip()` after the undo
    window does nothing to playback, and clears a skipped banner that is still showing.
  - *Banner expiry.* The skipper hides the skipped banner on the first tick at or after
    `undoUntil`, and there are no ticks while paused (an engine may emit nothing then). There is
    no timer: the view hides the skipped banner, and its Go back, when its own clock passes the
    banner's `undoUntil`, and a Go back pressed after that clears the banner (above). The undo
    window is clock time and keeps running while paused.
  - *Finish.* `finish()` clears `banner`. Finishing during the undo window keeps the landing
    point as the final position (the pending target if the engine has not caught up). After
    `finish()` nothing ticks, and undo and accept do nothing.
  - *End guard.* A break guarded by R5 plays, and the recording finishes as any other.
- **Screen access** (M3-4). `engine` is public so the player screen can put the engine's picture
  on screen (`VLCPlayerEngine.videoView`); controls never go to it directly. The track properties
  read the engine at the moment they are asked (tracks appear once the media has opened).
  `selectAudioTrack` / `selectSubtitleTrack` (nil = subtitles off) reach the engine only while the
  session is active, like every other control. `skip(by:)` is `skipForward` with a given length:
  it adds up from the seek base and clamps the same way; the Remote app's buttons send their own
  interval ("10"), which the screen passes through rather than the settings' step.
- **Lifetime.** The session owns its tasks. Released without `finish()`, it is freed and its
  snapshot loop is cancelled, but no final save is possible from `deinit`: the player screen
  must call `finish()` when it closes.

## 6. Features (`MythwatchFeatures`)

View models are `@MainActor @Observable final class`. They take their dependencies in `init`.
Views never call a service directly.

```swift
public enum Loadable<Value: Sendable>: Sendable { case idle, loading, loaded(Value), failed(UserMessage) }
extension Loadable { var value: Value?; var message: UserMessage?; var isIdle: Bool; var isLoading: Bool }
extension Loadable: Equatable where Value: Equatable {}
public struct UserMessage: Sendable, Equatable { title: String; detail: String; canRetry: Bool }
extension UserMessage {
    init(_ error: BackendError)          // the one place BackendError becomes user text
    static let unexpected: UserMessage   // any other failure; never shows the error's description
}
```

**Wording.** Written for someone on a sofa with a remote: what happened and what to try, in
short sentences; no error codes, no jargon, no exclamation marks, no blame. Titles use title
case (tvOS alert style). The strings inside `BackendError` cases (transport descriptions, HTML
bodies, internal notes) are diagnostics and are **never shown**; the one exception is the version
string of `.unsupportedVersion`, which the detail names. `canRetry` means trying the same thing
again could succeed (the view offers Try Again); when it is false the detail says what to do
instead.

| Case | Title | Detail | `canRetry` |
| --- | --- | --- | --- |
| `.unreachable` | Can't Reach Your MythTV Backend | Make sure the backend is turned on and connected to your home network, then try again. If that doesn't help, check the address in Settings. | yes |
| `.timedOut` | Your MythTV Backend Didn't Answer in Time | It may be busy or still starting up. Wait a moment, then try again. | yes |
| `.http` | Your MythTV Backend Had a Problem | It couldn't answer just now. Try again in a moment. If this keeps happening, check that the address in Settings is your MythTV backend. | yes |
| `.malformedResponse` | Mythwatch Didn't Understand the Reply | The address in Settings may not be a MythTV backend, or the backend sent something unexpected. Check the address, then try again. | yes |
| `.notFound` | This Recording Is No Longer Available | It may have been deleted. Go back and refresh to see what's on the backend now. | no |
| `.rejected` | Your MythTV Backend Turned That Down | It wouldn't do what Mythwatch asked, so nothing was changed. | no |
| `.unsupportedVersion(v)` | This Version of MythTV Isn't Supported | Your backend is running MythTV *v*, which this version of Mythwatch can't work with. (Blank *v*: "running a version of MythTV, which …".) | no |
| `.notAuthorized` | Your MythTV Backend Wants a Sign-In | Mythwatch can't sign in to a backend yet, so it can only use one that doesn't ask for a password. | no |
| any other error (`unexpected`) | Something Went Wrong | Mythwatch ran into a problem it didn't expect. Try again. | yes |
| the player's engine failed (`playbackFailed`, M3-4) | Can't Play This Recording | Mythwatch couldn't get the video from your MythTV backend. Make sure the backend is turned on, then try again. Mythwatch will pick up where you left off. | yes |

`.malformedResponse` is retryable because a cut-off reply from a busy backend is transient; a
host that is not a MythTV backend fails the same way again and the detail points at Settings.

### 6.1 Library building (pure functions)

```swift
public struct Show: Identifiable, Hashable, Sendable {
    id: String; title: String; kind: ProgramKind; poster: ArtworkReference?
    episodeCount: Int; unwatchedCount: Int; newest: Date; recordings: [Recording]
}
public struct Library: Sendable, Equatable { continueWatching: [Recording]; recentlyRecorded: [Recording]; shows: [Show] }
public struct Season: Identifiable, Hashable, Sendable { id: Int?; title: String; episodes: [Recording] }

public enum LibraryBuilder {
    public static func build(from recordings: [Recording]) -> Library
    public static func seasons(of show: Show) -> [Season]
    public static func sortTitle(_ title: String) -> String
}
```

Input order never matters: the same recordings in any order give an identical `Library`. All
string comparison is Swift's `String <` (Unicode canonical order, no locale), so "10" sorts before
"2". `deletePending` recordings are dropped first and take no part in anything below; a show whose
recordings are all `deletePending` does not exist. "Newer" means later `recordingStart`, then
higher `id`.

- **Normalised title:** case- and diacritic-folded (`locale: nil`), surrounding whitespace removed,
  inner whitespace runs collapsed to one space.
- **Grouping key and `Show.id`:** `"series:" + seriesKey` when `seriesKey` is non-blank, otherwise
  `"title:" + normalised title`. The id is the key, so it is stable across refreshes and a keyed
  show cannot collide with a title show. A keyless recording never joins a keyed group; two
  recordings with the same title but different keys are different shows.
- **Show title:** the most common title in the group (compared after trimming surrounding
  whitespace); a tie goes to the smaller title.
- **Show fields:** `kind` is the most common kind among the
  recordings, ignoring `.unknown` unless every recording is `.unknown`; a tie goes to the kind of the
  newest recording that has one of the tied kinds (so one mis-tagged airing cannot turn a series
  into a movie). `poster` is the first `.poster` artwork of
  the newest recording that has one, else nil. `newest` is the latest `recordingStart`.
  `recordings` is newest first. `episodeCount` counts recordings (the same episode recorded twice
  counts twice); `unwatchedCount` counts those without `watched`.
- **`sortTitle`:** the normalised title with leading non-alphanumeric characters dropped, then a
  leading "the ", "a " or "an " dropped only when more text follows it ("The", "A" and "An" keep
  their names). A title with no letters or digits keeps its punctuation; a blank title gives "".
- **Shows order:** by `sortTitle`, then by title, then by id.
- **Continue Watching:** `hasResumePosition && !watched` (recordings still being recorded are
  included), newest `lastModified` first, ties newer first, at most 20 after filtering and sorting.
- **Recently Recorded:** newer first, at most 20. Watched and in-progress recordings are included.
- **Seasons:** grouped by `season`; numbered seasons ascending (`id` the number, title "Season 3"),
  then the `nil` group (`id` nil, title "Other Episodes"), which is also the only season of a show
  with no season numbers. Inside a season: `episode` ascending with no episode number last, then
  `recordingStart` ascending, then `id` ascending. A show whose `kind` is `.movie` gets one season
  (`id` nil, title "") holding all its recordings (several airings), ordered by `recordingStart`
  ascending then `id`. A show with no recordings has no seasons.

### 6.2 Settings

```swift
public struct AppSettings: Sendable, Equatable, Codable {
    var backend: BackendConnection?
    var commercialSkipMode: CommercialSkipMode = .auto
    var skipForwardSeconds: Int = 30          // choices 10, 15, 30, 60
    var skipBackwardSeconds: Int = 10         // choices 5, 10, 15, 30
    var deinterlace: Bool = true
    var askBeforeDelete: Bool = true
}
public protocol SettingsStore: Sendable {
    func load() -> AppSettings
    func save(_ settings: AppSettings)
}
```

`UserDefaultsSettingsStore` stores one JSON blob under the key `settings.v1` and takes its
`UserDefaults` in `init`. It is `@unchecked Sendable` (the SDK does not declare `UserDefaults`
`Sendable`; the store holds one immutable reference to a thread-safe object). `InMemorySettingsStore`
lives in test support.

Loading never throws and never discards more than it must:

- No value, a value under the key that is not `Data`, empty data, data that is not JSON, or JSON
  that is not an object: the whole of `AppSettings()` (defaults).
- Unknown keys are ignored. A missing key loads as that field's default and the other fields keep
  their stored values (`AppSettings` has a hand-written `init(from:)`, so settings added in a later
  version never wipe an existing user's).
- A field whose value has the wrong type, an unknown `commercialSkipMode` string, or a skip step
  outside its choices (forward 10/15/30/60, backward 5/10/15/30; exposed as
  `AppSettings.skipForwardChoices` / `skipBackwardChoices`) loads as that field's default; the other
  fields are unaffected. Values are not clamped to the nearest choice.

`CommercialSkipMode` (section 5.1) is the only `MythwatchPlayback` type `AppSettings` needs; it
was added ahead of task M4-1 so M2-1 could build.

`BackendAddress.parse(_ text: String) -> BackendConnection?` is pure and makes no request. Rules,
applied after trimming surrounding whitespace and newlines:

- Accepts `host`, `host:port`, `http://host`, `http://host:port`, and the same with `https://`.
  Default scheme `http`; default port 6544 whatever the scheme (`https://host` gives
  `https://host:6544`). The result's `baseURL` always has scheme, host and explicit port, and no
  path, query or fragment, e.g. `http://host:6544`.
- The scheme is case-insensitive and must be `http` or `https`; anything else (`ftp://host`) is nil.
- The host is lower-cased (`MyBackend.LOCAL` gives `mybackend.local`). It must be a name of
  dot-separated non-empty labels of ASCII letters, digits, `-` and `_` (so IPv4 literals and
  `.local` names are accepted unchanged), or a bracketed IPv6 literal (`[::1]`, with or without a
  port). An unbracketed IPv6 address, an empty host, or a leading, trailing or doubled dot is nil.
- The port must be 1 to 65535, ASCII digits only; `host:0`, `host:70000`, `host:`, `host:notaport`
  are nil.
- A single trailing `/` alone is ignored (`http://host/` gives `http://host:6544`). Any other path
  (`host/path`, `host//`), any query (`host?x=1`), any fragment, user-info (`user@host`), or space
  inside the address is nil.

### 6.3 Composition

```swift
@MainActor @Observable public final class AppModel {
    public init(settings: any SettingsStore, connector: BackendConnector,
                makeEngine: @escaping @MainActor () -> any PlayerEngine,
                discovery: any BackendDiscovery,
                now: @escaping @MainActor () -> ContinuousClock.Instant)
    public private(set) var session: Loadable<BackendSession>      // .idle = not connected and not connecting
    public func connect() async                                    // reads settings, probes, builds the adapter
    public func makeLibraryModel() -> LibraryViewModel             // added by M2-5
    public func makeShowModel(_ show: Show) -> ShowViewModel       // added by M2-5
    public func makeEpisodeDetailModel(_ recording: Recording) -> EpisodeDetailModel   // added by M2-5
    public func makePlaybackSession(_ recording: Recording, start: StartPoint) -> PlaybackSession   // added by M3-2
    public func finishPlayback(_ session: PlaybackSession) async -> PlaybackOutcome   // added by M3-4; @discardableResult
    public func retryPlayback(_ failed: PlaybackSession, recording: Recording) async -> PlaybackSession   // added by M3-4
    public func makeSettingsModel() -> SettingsViewModel           // added by M2-6
    public func makeOnboardingModel() -> OnboardingViewModel       // added by M2-6
    public func makeArtwork() -> ArtworkURLs                       // added by M2-7; needs a loaded session
    public var savedSettings: AppSettings { get }                  // added by M2-7; reads the store each time, not observed
    public var isDemo: Bool { get }                                // added for the demo: the loaded session is the built-in backend
    public func returnedToForeground() async                       // added by M5-3; see "Return to the foreground"
}
public struct BackendSession: Sendable, Identifiable { let id: UUID; let info: BackendInfo; let adapter: any BackendAdapter; let adapterName: String }   // public init(info:adapter:adapterName:); id is new for every session made

public protocol BackendDiscovery: Sendable { func discover() -> AsyncStream<[DiscoveredBackend]> }
public struct DiscoveredBackend: Identifiable, Hashable, Sendable { id: String; name: String; connection: BackendConnection }

// Bonjour discovery (M5-2), in MythwatchFeatures
public struct BonjourService: Hashable, Sendable { name: String; type: String; domain: String }
public struct BonjourResolution: Hashable, Sendable { hostTarget: String; port: Int; txt: Data }
public protocol BonjourBrowsing: Sendable { func browse(type: String) -> AsyncStream<Set<BonjourService>> }
public protocol BonjourResolving: Sendable { func resolve(_ service: BonjourService) async -> BonjourResolution? }
public enum MythBackendAdvertisement {                           // pure
    static let serviceType: String                               // "_mythbackend._tcp"
    static func txtStrings(_ txt: Data) -> [String]
    static func backend(_ service: BonjourService, _ resolution: BonjourResolution) -> DiscoveredBackend?
}
public final class BonjourBackendDiscovery: BackendDiscovery {
    public init(browser: any BonjourBrowsing, resolver: any BonjourResolving)
    public static func onLocalNetwork() -> BonjourBackendDiscovery   // NetworkBonjourBrowser + DNSServiceBonjourResolver
}
```

**Bonjour discovery** (M5-2; the advertisement is described in `BACKEND-V35.md` "Discovery").

- **Mapping** (`MythBackendAdvertisement.backend`). A TXT string equal to `slave` (any case) skips
  the instance; a missing or other TXT is kept. The API port is the advertised port minus 6 and
  must be 1...65535. The host is the host target without its trailing dot; the connection is
  `BackendAddress.parse("<host>:<port>")`, so it is lower-cased, validated and equal to the same
  address typed by hand (anything that does not parse is skipped). `id` is the instance name;
  `name` is the instance name without a leading `Mythbackend on ` (any case), or the whole name if
  that would leave nothing. `txtStrings` reads length-prefixed strings and stops at one that runs
  past the end.
- **Discovery** (`BonjourBackendDiscovery.discover()`). Each call opens its own browse of
  `_mythbackend._tcp` at once. A browse report lists every instance present. A newly present
  instance is resolved once; while it resolves it is not listed. An instance that leaves is removed
  and its resolve cancelled; an answer for an instance that has left, or for an earlier appearance
  of one that came back, is ignored. An instance that fails to resolve (nil) or maps to nil is not
  listed, and is resolved again only if it leaves and returns. The list is sorted by `name`, then
  `id`. The first browse report always yields a list (empty if nothing is resolved yet); after
  that a list is yielded only when it changes. The stream ends when the browse ends; dropping the
  stream stops the browse and cancels every resolve.
- **Production ports** (`NetworkBonjour.swift`, not used by package tests). `NetworkBonjourBrowser`
  uses `NWBrowser` in the `local.` domain; the stream ends if the browser fails or is cancelled and
  stays open while it waits (for example for local network permission). `DNSServiceBonjourResolver`
  uses `DNSServiceResolve` on any interface, takes the first answer, and gives nil on an error,
  after 5 s, or on cancellation. The app's composition root uses `BonjourBackendDiscovery.onLocalNetwork()`.

The app target builds exactly one `AppModel` with production implementations. Tests build it
with fakes. This is the only place concrete types are chosen.

`makePlaybackSession(_:start:)` needs a loaded session (same precondition as the other
factories) and builds a `PlaybackSession` from that session's adapter services, a new engine from
`makeEngine`, `settings.load().playbackSettings` read at that moment, and the model's `now`.

`finishPlayback(_:)` is what the player screen's owner calls when the screen closes: it awaits
`session.finish()` and only then `reloadAfterPlayback()` on the newest library model (held
weakly; nothing if there is none), so the refresh sees the final write. `retryPlayback(_:recording:)`
is Try Again: it awaits `finish()` on the failed session (which keeps the last trusted position)
and returns a new, unstarted session with `.resume`; it does not reload the library.

`makeEpisodeDetailModel(_:)` wires the model's `onChange` to the newest library model and the
newest show model made by `makeShowModel(_:)` (both held weakly), so a delete on the episode page
is right on the show page and in the library when the user goes back, with no fetch. `savedSettings`
is how Root decides Onboarding (§7) and how pages read `askBeforeDelete`. `BackendSession.id` lets the
Recordings tab tell a new session (another backend, or a reconnect) from the one it shows.

`makeSettingsModel()` and `makeOnboardingModel()` give the new model the app's settings store,
connector and discovery, and two closures over the `AppModel` (held weakly, so a model never keeps
the app model alive): the current `session` and `connect()`. A model reaches the app model only
through those.

**Connection flow** (`AppModel.connect()`, built in M2-4). `init` does nothing: `session` starts
`.idle` and settings are not read until `connect()`. Each `connect()` reads the backend address
from the settings store, then:

- **No backend configured:** any attempt in flight is cancelled, `session` becomes `.idle`, and
  nothing is sent. So `.idle` means "not connected and not connecting": no backend configured, or
  `connect()` not called yet. (Root decides whether to show Onboarding from the settings, not
  from `.idle` alone.)
- **Same address as the attempt in flight:** the call joins that attempt and returns when it
  finishes. It does not probe again, so two concurrent calls send one probe.
- **Different address from the attempt in flight:** the old attempt is cancelled and its outcome
  is ignored, success or failure, whenever it arrives; only the newest attempt may change
  `session`.
- **While connecting:** `session` is `.loading`, except when it already holds a session loaded
  from the same address: that session stays visible until the new outcome replaces it (as a
  library refresh keeps old content visible, §6.4). After a failure, or for a different address,
  it is `.loading`: an old backend's session is never shown for a new address.
- **Outcome:** success gives `.loaded(BackendSession)`; failure gives `.failed(UserMessage)`
  (from the `BackendError`, or `UserMessage.unexpected` for anything else), replacing any earlier
  session. A backend that stops answering is reported, not hidden behind a stale session.
- **Cancellation:** an attempt belongs to the model, not to the caller. Cancelling the task that
  called `connect()` does not cancel the attempt (the caller still waits for it, and the result
  is applied). The model cancels an attempt only when it supersedes it, and a superseded attempt
  never touches `session`, so a cancelled request (which `URLSessionTransport` reports as
  `.unreachable`) never becomes a message.

### 6.4 View models

| View model | State | Actions |
| --- | --- | --- |
| `LibraryViewModel` | `library: Loadable<Library>`, `isRefreshing`, `refreshProblem: UserMessage?` | `load()`, `refresh()`, `reloadAfterPlayback()`, `apply(_ change: RecordingChange)` |
| `ShowViewModel` | `show`, `seasons: [Season]`, `selectedSeason: Season?`, `isEmpty`, `problem: UserMessage?` | `select(season:)`, `toggleWatched(_:)`, `delete(_:allowRerecord:)`, `dismissProblem()`, `apply(_ change: RecordingChange)` |
| `EpisodeDetailModel` | `recording`, `resumePosition: Duration?`, `bookmark: Duration?`, `startOptions: [StartOption]`, `isLoading`, `problem: UserMessage?`, `isDeleting`, `isDeleted`, `offersDelete` | `load()`, `delete(allowRerecord:)`, `playbackFinished(_ outcome: PlaybackOutcome)`, `dismissDeleteOffer()`; start points offered: Resume (if position), Play from Bookmark (if bookmark), Play from Beginning |
| `SettingsViewModel` | `addressText`, `commercialSkipMode`, `skipForwardSeconds`, `skipBackwardSeconds`, `deinterlace`, `askBeforeDelete` (all editable); `connectionTest: Loadable<BackendInfo>`, `backendInfo`, `adapterName: String?`, `addressHint`, `discovered`, `canTestConnection`, `canSave`, `hasUnsavedChanges`, `isReconnecting`, `reconnectProblem: UserMessage?`, `editedSettings: AppSettings?` | `testConnection()`, `save()`, `select(_ backend:)`, `startDiscovery()`, `stopDiscovery()` |
| `OnboardingViewModel` | `addressText` (editable); `connectionTest`, `connectState: Loadable<BackendInfo>`, `adapterName`, `addressHint`, `discovered`, `canTestConnection`, `canConnect`, `isConnecting` | `testConnection()`, `connect()`, `select(_ backend:)`, `startDiscovery()`, `stopDiscovery()` |

```swift
LibraryViewModel(recordings: any RecordingsService)
ShowViewModel(show: Show, recordings: any RecordingsService, onChange: (@MainActor (RecordingChange) -> Void)? = nil)
EpisodeDetailModel(recording: Recording, state: any PlaybackStateService, recordings: any RecordingsService,
                   onChange: (@MainActor (RecordingChange) -> Void)? = nil)
SettingsViewModel(settings: any SettingsStore, connector: BackendConnector, discovery: any BackendDiscovery,
                  session: @MainActor () -> Loadable<BackendSession>, reconnect: @MainActor () async -> Void)
OnboardingViewModel(...)   // the same five parameters
// toggleWatched(_:), delete(_:allowRerecord:) and EpisodeDetailModel.delete(allowRerecord:) are `@discardableResult` and return Task<Void, Never>
public struct ArtworkURLs: Sendable {   // pure; asks the MediaLocator for URLs and sends nothing
    public init(media: any MediaLocator)
    public func poster(for show: Show, maxWidth: Int) -> [URL]
    public func poster(for recording: Recording, maxWidth: Int) -> [URL]
    public func fanart(for show: Show, maxWidth: Int) -> URL?
    public func thumbnail(for recording: Recording, maxWidth: Int) -> [URL]
}
public enum RecordingChange: Sendable, Equatable { case watched(RecordingID, Bool); case deleted(RecordingID) }
public struct StartOption: Identifiable, Sendable, Equatable {   // ready to render
    public var point: StartPoint; public var title: String; public var position: Duration?; public var id: String
}
```

After a write (`toggleWatched`, `delete`), update local state optimistically and roll back with a
`UserMessage` on failure. Delete removes the recording from the library immediately; the backend
deletes asynchronously, so a refresh shortly after must also filter `deletePending`.

All text a view shows comes from `UserMessage(error)` (anything that is not a `BackendError` gives
`UserMessage.unexpected`) or from a label table kept in one place (`EpisodeLabels`). Models name
intent (`select(season:)`), never a remote gesture. A model takes the service protocols it needs,
not the adapter. The factory methods on `AppModel` need a loaded session; asking for a model
without one is a programmer error and traps (`preconditionFailure`). The exceptions are
`makeSettingsModel()` and `makeOnboardingModel()`: those screens exist before and without a session.

**Library rules** (`LibraryViewModel`)

- `load()` fetches when nothing is loaded (idle or failed): `.loading`, then `.loaded` (built with
  `LibraryBuilder.build`) or `.failed(UserMessage)`; `canRetry` is the message's. When a library is
  already loaded `load()` does nothing, so a view that reappears does not fetch again.
- `refresh()` always fetches. With content on screen the content stays visible and `isRefreshing`
  is true; success replaces it. A failed refresh keeps the old library and sets `refreshProblem`
  (the view may show a banner); `refreshProblem` clears when the next fetch starts. A failed
  first load or retry is `.failed` (there is no content to keep).
- One fetch at a time. A `load()` or `refresh()` made while one runs joins it and returns when it
  finishes, so nothing is fetched twice and an older answer cannot overwrite a newer one.
- `reloadAfterPlayback()` is `refresh()` under the name the player screen calls when it closes.
  It is a method, not a subscription: the model knows nothing about the player.
- Cancellation (also `EpisodeDetailModel.load()`): the fetch belongs to the model and is cancelled
  only when every caller waiting for it has been cancelled. A cancelled fetch publishes nothing, so
  no message is shown (`URLSessionTransport` reports cancellation as `.unreachable`), and the model
  returns at once to the state it had before the fetch: `.idle` after a cancelled first load, the
  old content after a cancelled refresh, the old failure after a cancelled retry.

**Show rules** (`ShowViewModel`)

- `seasons` is `LibraryBuilder.seasons(of: show)`. The first season is selected until
  `select(season:)` picks another (a season the show does not have is ignored). If the selected
  season no longer exists, `selectedSeason` is the first season left, and the old selection returns
  if the season does. `selectedSeason` is nil only when the show has no recordings.
- `isEmpty` is true when the show has no recordings left (every one deleted, optimistically or for
  good): the view should close. `show` keeps its title and poster. A failed delete of the last
  recording makes `isEmpty` false again.
- `toggleWatched(_:)` and `delete(_:)` change local state before the call returns and return a task
  that ends when the write has; a view may ignore it. A write is never cancelled by its caller.
  A failed write restores the state and sets `problem` (a message, never raw error text); `problem`
  clears when the next write starts or on `dismissProblem()`.
- Watched writes to one recording are sent one at a time. A toggle made while a write is in flight
  waits for it and is then sent only if the backend's last confirmed state differs from what is
  wanted (on, off, on sends one write). A failed write returns the screen to the last
  confirmed state; an earlier failure never undoes a later toggle, and a later failure never
  rolls back past an earlier success. Writes to different recordings do not wait for each other.
- `delete(_:allowRerecord:)` sends `RecordingsService.delete(id:allowRerecord:)` with the
  caller's choice (M5-1; owner, 2026-11-15: the user is asked each time). The model has no
  confirmation state: the dialog is the view's concern. A failed delete puts the recording
  back in its place (newest first) with any watched change made meanwhile.
- Consistency: after each *successful* write the show model calls its `onChange` closure with a
  `RecordingChange`. `AppModel.makeShowModel` wires it to the newest library model made by
  `makeLibraryModel()` (held weakly), which `apply`s the change to its recordings and rebuilds the
  library with `LibraryBuilder.build` at once: counts, shelves and the show's presence are right
  when the user goes back, with no fetch. A fetch already running when a change is applied predates
  it, so its answer is dropped and the list is fetched again. Failed and rolled-back writes are not
  reported.
- `apply(_:)` takes in a change another screen has already made (the episode page's delete, wired by
  `AppModel.makeEpisodeDetailModel`). It sends nothing and does not call `onChange`. `.deleted`
  removes the recording and updates the counts (so the last one empties the show); `.watched` sets
  the mark, unless this page's own watched write to that recording is in flight (the page's newest
  wish wins). A recording the show does not have is ignored.

**Return to the foreground** (M5-3; owner, 2026-11-16: retry on return). Root calls
`AppModel.returnedToForeground()` when the scene goes from background to active (launch is left to
Root's `connect()`). When `session` is `.failed` with a message whose `canRetry` is true, it calls
`connect()`; in every other state (idle with or without a saved backend, connecting, loaded, or a
failure that trying again cannot fix, such as an unsupported version) it does nothing and sends
nothing, so a loaded session and the screens and navigation built on it stay as they are.

**Episode detail rules** (`EpisodeDetailModel`)

- `load()` fetches the resume position and the bookmark at the same time. `startOptions` are, in
  order: Resume (when there is a resume position), Play from Bookmark (when there is a bookmark),
  Play from Beginning (always, including before `load()` and after a failed fetch). A position of
  zero or less counts as none; there is no other threshold (`minimumResumePosition` belongs to
  `PlaybackSession`).
- If one fetch fails the other's result is still used. The failure is shown: `problem` holds the
  message (the first failure's when both fail) and clears when the next load starts. A failed
  load keeps what an earlier load found.
- Labels are "Resume from 12:34", "Play from Bookmark at 1:02:03" (whole seconds; hours only from
  one hour) and "Play from Beginning", built in `EpisodeLabels`.
- **Delete** (owner, 2026-11-15). `delete(allowRerecord:)` sends
  `RecordingsService.delete(id:allowRerecord:)` with the caller's choice (M5-1) and, unlike the show page, is not optimistic: the page closes when it succeeds, so a failure must
  keep the page up to be seen. While it is in flight `isDeleting` is true and another `delete()`
  joins it (nothing more is sent, whatever its choice); after a success `isDeleted` is true, `onChange(.deleted(id))` is
  called and later calls send nothing. A failure sets `problem` (which clears when the next delete or
  load starts) and leaves `isDeleted` false. The caller cannot cancel it. Confirming
  (`askBeforeDelete`) is the view's job; the view closes the page when `isDeleted` becomes true.
- **Offer to delete after playback** (M5-1). The page passes the player's `PlaybackOutcome` to
  `playbackFinished(_:)`. `offersDelete` becomes true when `reachedEnd` and the recording is
  neither deleted nor being deleted, and false for any other outcome. `dismissDeleteOffer()` and
  starting a delete clear it. It sends nothing; the view shows the offer as a dialog.
- **Try Again** (M5-3). `canRetryLoad` is true while `problem` came from `load()` and its
  `canRetry` is true; the view then shows Try Again on the page's banner, which calls `load()` and
  leaves the viewer on the page. A problem from a failed delete never sets it (Delete is the
  retry), and starting a delete clears it with the problem.

**Transport rules** (`TransportModel`, M3-4)

```swift
@MainActor @Observable public final class TransportModel {
    public init(session: PlaybackSession, recording: Recording, now: @escaping @MainActor () -> ContinuousClock.Instant)
    public enum Panel { case info, audio, subtitles }; public enum BackResult { case handled, leave }
    public static let hideAfter: Duration = .seconds(5)
    // state: status (as of the last tick), controlsVisible, hideAt, panel, scrubPosition, scrubPreviewAt, audioTracks, subtitleTracks,
    //        selectedAudioTrack, selectedSubtitleTrack; derived: isPlaying, isWaiting, hasEnded,
    //        failure: UserMessage?, notice: String?, position, duration, progress, elapsedText, remainingText
    // M4-3: public enum CommercialBanner { case skipped(Duration), offer }
    //       derived: commercialBanner: CommercialBanner?, bannerHidesAt, breakSegments: [ClosedRange<Double>]
    // intents: tick(), showControls(), select(), playPause(), play(), pause(), skipForward(),
    //          skipBackward(), skip(by:), seek(to:), scrub(by:), commitScrub(), cancelScrub(),
    //          back() -> BackResult, openPanel(_:), closePanel(), selectAudioTrack(_:),
    //          selectSubtitleTrack(_:), setBookmark() async, goBack(), skipCommercials()
    public static func timeText(_ d: Duration) -> String
}
```

- **No timer.** The screen calls `tick()` when the session's snapshot changes and when `hideAt`
  arrives. `tick()` notes when playing began and hides the controls once `hideAt` has passed.
- **Status as of the last tick** (owner, 2026-11-16). `status` is copied from the snapshot by
  `tick()`, and `isPlaying`, `isWaiting`, `hasEnded` and `failure` read it, so a position update
  notifies only readers of the position (`position`, the time texts, `progress`). Reading the
  snapshot directly redrew the whole player about four times a second while playing, which made
  focus in the panel hard to move.
- **Auto-hide** (owner, 2026-11-15: only while playing). `hideAt` is 5 s after the later of the
  last input and the moment playing began; it is nil (no hiding) while not `.playing` (paused,
  loading, buffering, failed), while scrubbing, while the panel is open, or when already hidden.
  Any status other than `.playing` shows the controls again. Every intent counts as input.
- **Scrubbing** happens only while paused; a swipe while playing only shows the controls.
  `scrub(by:)` takes full swipes across the touch surface (1 = one, negative = left) and moves a
  preview from the video's position: one swipe is a fifth of the duration, at least 60 s, or 600 s
  when the duration is unknown, clamped to `0...duration` (at 0 only without one). Nothing is
  seeked until `commitScrub()` (does not play); `cancelScrub()` drops the preview.
  *Frame preview* (owner, 2026-11-16): when the preview rests for `scrubPreviewDelay` (0.4 s;
  `scrubPreviewAt` says when, and the screen calls `tick()` then), `tick()` seeks the paused video
  to it so its frame shows (VLC redraws a paused seek; checked on the owner's Apple TV), once per
  resting place; the scrub goes on. `cancelScrub()`, Back and opening the panel then seek the video
  back to where the scrub began; a commit, a skip or `seek(to:)` leaves it where it is. `select()`
  commits a scrub, else toggles play/pause; `playPause()` commits a scrub and then toggles; a skip
  or `seek(to:)` cancels a scrub and acts from the video's position; opening the panel cancels it.
- **Back.** `back()` cancels a scrub, else closes the panel (`.handled`), else returns `.leave`
  and the screen closes.
- `play()` / `pause()` act only when they change something (remote commands, not toggles).
- **Touch** (M6-4, SPEC 11). `scrub(to:)` is the phone scrubber's drag: it begins or moves a
  scrub to an absolute place, clamped to `0...duration`, whether playing or paused. While playing
  the video plays on, no preview is scheduled and only `commitScrub()` seeks (cancel seeks
  nothing); while paused the frame preview works as for `scrub(by:)`. `toggleControls()` is a tap
  on the picture: while playing with the controls up (and no scrub or panel) it hides them at
  once; otherwise it is `showControls()`.
- **Leaving the foreground** (M6-2, SPEC 11). `leftForeground()` cancels a scrub (putting a
  previewed video back) and then acts as `pause()`, so a playing video pauses and the position is
  saved (§5.2 "Other saves"). Nothing happens on return: the controls are up and the viewer
  presses Play. Both player screens call it when their scene phase becomes `.background` (not
  `.inactive`, which overlays such as Control Centre pass through).
- **Time.** `timeText` is `m:ss` under an hour, else `h:mm:ss`, rounded down. `elapsedText` is the
  preview while scrubbing, else the video's position; `remainingText` is `-` and the time left,
  rounded up so the two add up, nil without a duration (known and above zero), as is `progress`.
- `failure` is `UserMessage.playbackFailed` while the snapshot is `.failed`; `hasEnded` while it is
  `.ended` (the screen closes; owner, 2026-11-15); `isWaiting` while loading or buffering;
  `notice` is the session's `problem`.
- **Panel.** `openPanel(_:)` (default `.info`) and each track selection read the tracks from the
  session. `setBookmark()` is the session's `setBookmarkHere()` (owner, 2026-11-15: a button in the
  Info tab); a failure shows in `notice`.
- **Commercials** (M4-3). `commercialBanner` follows the session's `banner`: `.skipped(distance)`
  for `.skipped(distance, undoUntil:)`, `.offer` for `.offer(_)`. A skipped banner is hidden once
  this model's clock reaches its `undoUntil`, even while the session still holds it (no ticks
  reach the session while paused, §5.2 "Banner expiry"); `tick()` records the expiry so the screen
  redraws, and `bannerHidesAt` is that `undoUntil` while the skipped banner shows (nil otherwise),
  so the screen calls `tick()` then, as it does for `hideAt`. An offer never expires on its own.
  `select()` commits a scrub first; otherwise, while a banner shows, it acts on it (`.skipped`:
  `goBack()`; `.offer`: `skipCommercials()`) instead of toggling play/pause. `playPause()` always
  toggles. `goBack()` is the session's `undoCommercialSkip()` (after the window it only clears the
  session's banner) and `skipCommercials()` its `acceptSkipOffer()`; both count as input.
  `breakSegments` are the session's `breaks` as shares of `duration`, in every mode, each cut at
  the duration and dropped if it starts at or after it; empty without a duration. Wording is the
  screen's (`Labels`): "Skipped commercials · 2:56" beside a Go Back button, and Skip Commercials.

**Address rules** (`SettingsViewModel` and `OnboardingViewModel`)

- **Address text.** The field's text is read with `BackendAddress.parse`. A blank text (only
  whitespace) is *empty*; text that is not blank and does not parse is *invalid*; anything else is
  *valid*. Two texts that parse to the same `BackendConnection` are the same backend (`host` and
  `http://host:6544`). `addressHint` is the plain-English line "That doesn't look like an address.
  Try something like 192.168.1.20 or mybackend.local." for invalid text; for valid text whose host
  is a bare name (one label, not an IP literal, not `localhost`) it is "Apple TV usually can't find
  a backend by its name alone. Try *host*.local, or the backend's IP address." (tvOS does not
  resolve bare names: settled on the owner's Apple TV in M2-7, through `URLSession` and VLC alike,
  while `basement.local` worked); it is nil for other valid text and for empty text. It is built
  in `SetupLabels`. `canTestConnection` is true only for valid text, bare names included.
- **Test connection.** `testConnection()` does nothing unless the address is valid. Otherwise
  `connectionTest` goes `.loading`, then `.loaded(BackendInfo)` or `.failed(UserMessage)` (any
  error other than a `BackendError` gives `UserMessage.unexpected`; an unsupported version gives
  the message that names the version). It probes and resolves an adapter for the address *as
  typed* with the injected `BackendConnector` (the models never build a transport), saves nothing
  and does not touch `AppModel.session`. Every call probes again.
- **Editing clears the result.** When the typed text comes to mean a different backend (or
  stops being valid, or is emptied) the test in flight is cancelled and `connectionTest` returns to
  `.idle`; a test result is never shown next to an address it was not run for. Another spelling of
  the same backend keeps the result.
- **One test at a time.** A test started for the address already being tested joins it (one probe).
  A test for another address cancels the one in flight, and only the newest test publishes, even if
  the older probe answers last. A test belongs to the model, not to its caller: cancelling the caller
  does not cancel it. A cancelled test publishes nothing (no error from the `.unreachable`
  `URLSessionTransport` reports for a cancelled request), and a test still running when the model is
  released is cancelled.
- **Adapter name.** After a successful test, `adapterName` is the factory's name for the tested
  backend. Settings also shows the live session's `adapterName` and `info` (`backendInfo`) while the
  typed address is the saved backend and `AppModel.session` is loaded; a test result takes over from
  it and clearing the test brings it back.
- **Discovery.** `startDiscovery()` opens one `BackendDiscovery.discover()` stream (calling it
  again while listening does nothing) and `discovered` holds the latest list. `stopDiscovery()` cancels
  the stream and empties `discovered`; later lists are ignored. (The stream closes when the
  cancelled listening task next runs on the main actor, so tests wait for it rather than check at
  once.) The view calls them from its appear
  and disappear hooks. A model that is released stops listening. `select(_:)` fills `addressText`
  with the backend and does nothing else (nothing is tested, saved or connected). The text is
  `host:port` for http and `https://host:port` for https, so it parses back to the same
  `BackendConnection`.

**Settings rules** (`SettingsViewModel`)

- The model starts from `SettingsStore.load()`; `addressText` shows the saved backend (empty when
  there is none). Edits stay in the model until `save()`; nothing is written per field.
- `skipForwardSeconds` / `skipBackwardSeconds` accept only `AppSettings.skipForwardChoices` /
  `skipBackwardChoices` (also on the model as `SettingsViewModel.skipForwardChoices` /
  `skipBackwardChoices`); any other value is ignored and the old one stays.
- An empty address means "no backend": it is saveable (it disconnects) but cannot be tested.
  An invalid address cannot be saved.
- `editedSettings` is the edits as an `AppSettings` (nil while the address is invalid).
  `hasUnsavedChanges` is true when it differs from what is saved, or when the address is invalid.
  `canSave` is true only when `editedSettings` exists and differs from what is saved, so Save is off
  when nothing changed. Recommendation for the UI: save when the user leaves the screen if `canSave`
  (a TV has no Cancel), and show the hint when the address is invalid.
- `save()` does nothing unless `canSave`. Otherwise it stores `editedSettings` through the
  `SettingsStore`, tidies the address text to the stored form, and, only if the backend changed
  (compared as parsed `BackendConnection`s, so spelling does not count, and including set,
  changed and cleared), calls `reconnect` (wired by the factory to `AppModel.connect()`) after the
  store holds the new value, and returns when it finishes. A change to playback or commercial settings
  alone never reconnects. While reconnecting `isReconnecting` is true; afterwards `reconnectProblem`
  holds the app's failure message (nil on success) until the next save starts. The screen shows
  what the save did through `hasUnsavedChanges`, `isReconnecting` and `reconnectProblem`.

**Onboarding rules** (`OnboardingViewModel`)

- `canConnect` is true only for a valid address and not while connecting. `connect()` does nothing
  otherwise.
- `connect()` loads the settings, sets `backend` (every other setting is kept), saves them, then calls
  `reconnect` (`AppModel.connect()`, which reads the settings) and reports through `connectState`:
  `.loading` while connecting, then `.loaded(BackendInfo)` (done; the screen can move on and
  `adapterName` is the live session's), `.failed(UserMessage)` with the app's message, or `.idle` if
  the app has no outcome to report. An outcome for an address that was edited away meanwhile is dropped
  (`.idle`).
- **A failed connect keeps the address in the settings.** The connect may fail only because the
  backend is switched off, retyping an address with a remote is slow, and the message already says
  to check the address. Consequences: `AppModel.session` is `.failed`, and a Root view that decides
  Onboarding from "no backend in settings" would leave Onboarding at the moment `connect()` saves the
  address. So Root must keep the Onboarding screen (and this model) on screen until `connectState`
  is `.loaded`, and must not rebuild it when settings change; on the next launch the saved address
  takes the user to the tabs, where the failure shows with Try Again and Settings.
- Editing the address so it means another backend returns a failed `connectState` to `.idle`.

**Demo rules** (owner, 2026-12-22)

- Onboarding: `canTryDemo` is true when the connector has a built-in backend and no connect is
  running. `tryDemo()` does nothing otherwise; it saves the built-in `connection` as the backend
  (every other setting kept) and connects exactly like `connect()`, whatever is typed, reporting
  through `connectState`.
- Settings: `isDemo` is true when the saved backend is the built-in one. `leaveDemo()` does nothing
  otherwise; it empties the address and calls `save()`, so no backend is saved (other settings as
  edited) and the app reconnects, which leaves `session` `.idle` and takes Root back to Onboarding.
- `AppModel.isDemo` is true while the loaded session came from the built-in connection.

**Artwork** (`ArtworkURLs`, from `AppModel.makeArtwork()`). Each call gives the URLs to try in
order; the view shows the first that loads and a titled placeholder when none does.

- A show's poster: the show's `poster` artwork, then the preview image of its newest recording.
- A recording's poster: its own first `.poster` artwork, then its preview image.
- A show page's fanart: the first `.fanart` of the newest recording that has one, else none.
- A landscape recording card: the recording's preview image.
- Widths requested are the caller's; the v35 locator rounds them up to 160/320/640/1280. Each new
  width makes the backend write a scaled copy once (BACKEND-V35), so screens use 320 (posters),
  640 (cards) and 1280 (episode page, fanart) only.

## 7. App target (`Mythwatch`)

SwiftUI only; no logic beyond layout, focus and navigation. Follow Apple's tvOS Human Interface
Guidelines: system fonts and materials, focus engine defaults, no custom focus effects unless a
stock control cannot do the job.

| Screen | Notes |
| --- | --- |
| Root | No backend saved (`AppModel.savedSettings.backend == nil` while `session` is `.idle`): Onboarding. Otherwise `TabView` with Recordings and Settings. Once shown, Onboarding and its model stay until `connectState` is `.loaded` (a failed connect has already saved the address, §6.4). Tabs come from `capabilities` (Live TV and Videos appear when an adapter offers them). Root calls `connect()` once at launch. |
| Onboarding | Discovered backends list, manual address field, Connect. Shows the detected version, or the unsupported-version message. Below them, when `canTryDemo`, a line explaining the demo and Try the Demo. |
| Recordings | Vertical scroll: Continue Watching shelf (landscape cards with a part-watched mark; a progress bar needs each recording's position, which the list does not carry), Recently Recorded shelf, then a poster grid of shows. Loading, empty and error states with Retry; a failed refresh is a banner over the content, with Try Again (`refresh()`) when the message's `canRetry` (M5-3). Refreshes when the app becomes active. A new `BackendSession.id` gives a new library model and an empty navigation stack. |
| Show | Fanart header, season picker (several seasons; one named season is a heading; a film's unnamed season draws nothing), episode list (title, S/E, air date, duration, watched or part-watched mark). Context menu: Mark Watched/Unwatched, Delete (see "Delete dialog"). Closes when `isEmpty`. |
| Episode detail | Synopsis, channel, recorded date, buttons per `EpisodeDetailModel` start points, Delete (see "Delete dialog"). After playback that reached the end (`offersDelete`), the same dialog titled "You've finished "X". Delete it?" with Keep as its cancel button. Closes when `isDeleted`. Reached from the shelves and from the show page. |
| Player | Full-screen video with our transport overlay, presented over the episode page by its start buttons. Binds to `TransportModel` (§6.4). See below. |
| Settings | Backend (address, detected version, adapter, Test Connection), discovered backends; in the demo (`isDemo`) the Backend section is instead the demo explanation and Leave the Demo, Playback (skip steps, deinterlace, ask before deleting), Commercials (mode), About (version, licences from the bundled `THIRD_PARTY_NOTICES.md`). Saves on leaving the tab when `canSave` (owner, 2026-11-15); the address hint shows while the text is invalid. Discovery runs while the screen is shown (also on Onboarding). |

**Demo** (owner, 2026-12-22). The composition root builds `BuiltInDemo` at launch over
`demo-clip.mp4` (90 s of Big Buck Bunny, CC BY 3.0, credited in `THIRD_PARTY_NOTICES.md`) and
`demo-still-1…4.jpg` in `Common/DemoMedia/`, and gives it to the connector; without the files there
is no demo. While `AppModel.isDemo`, the Recordings tab shows a Demo badge. Pages make
`makeArtwork()` with their model on appear, not in `body`: `body` can run once more after the
session has gone (leaving the demo, clearing the address), and the factories stop the app without
a session.

Screen wording that is not a `UserMessage`, an `addressHint` or a `StartOption.title` lives in one
app file, `Common/Labels.swift` (shared by both apps, §11). A page that makes its model on appear must put a view on screen
before the model exists (an empty view never appears, so the model would never be made).

**Delete dialog** (M5-1; owner, 2026-11-15 and 2026-11-16). Every Delete opens a dialog, whatever
`askBeforeDelete` says, because whether MythTV may record the programme again is asked each time.
Buttons: Delete (`allowRerecord: false`), Delete and Let MythTV Record It Again (`true`), Cancel.
With `askBeforeDelete` on, the message warns that the delete can't be undone; with it off, it only
explains the re-record choice. The buttons are built once (`DeleteChoices`) for both pages.

**Accessibility** (M5-3). Each card, poster and episode row is one VoiceOver element with a label
in words, built in `Labels` (`spokenCard`, `spokenShow`, `spokenEpisodeRow`): "Garden Tales,
Autumn Harvest 1, Season 2, Episode 1, Part watched"; a film gives its length in place of an
episode title ("The Long Voyage, 2 hours, Part watched"); a show gives its counts. Artwork,
the video surface and decorative symbols are hidden from VoiceOver. The player's progress bar is
one element labelled "Position" whose value is "12:34 of 45:00". Banners read as one element with
their Try Again button beside it. With Reduce Motion on, the player's panels fade instead of
sliding. Every screen must stay usable at the largest accessibility text size (UI test).

**UI tests** (owner, 2026-11-15: the real fakes). `MythwatchTestSupport` is linked into the app for
**Debug builds only**: the app target lists the package product, and its Release configuration sets
`EXCLUDED_SOURCE_FILE_NAMES = MythwatchTestSupport.o`, which drops it from the Release link. The
composition root imports it inside `#if DEBUG` only. Launched with `-MythwatchFakes`, a Debug build
runs on `DemoBackend` (§8): fakes over an invented library, a probe answered by `FixtureTransport`,
image URLs on a closed local port; nothing reaches a network backend. `-MythwatchFakesBackendSaved`
starts with the demo address saved (tabs), without it on Onboarding. For the M5-3 resilience tests,
`-MythwatchFakesEmpty`, `-MythwatchFakesUnreachable` and `-MythwatchFakesOutage` pick a
`DemoBackend.Scenario` (§8). Checked in M2-7: the Release
product has no `MythwatchTestSupport` symbols (`nm`) and links no extra library (`otool -L`).
The UI tests drive the remote (`XCUIRemote`) and find views by accessibility identifier.
`testLiveWalkthroughTakesScreenshots` runs only with `TEST_RUNNER_MYTHWATCH_LIVE_UI=1` against the
backend saved in the app's settings, and only moves focus, opens pages and goes back.

**Player controls** (Siri Remote):

| Input | Action |
| --- | --- |
| Play/Pause, or click centre | Toggle play/pause; shows the transport bar |
| Touch the touch surface (no click) | Shows the transport bar (owner, 2026-11-16) |
| Click left / right | Skip back / forward by the configured step |
| Swipe on the touch surface while paused | Scrub; click to commit, Menu to cancel |
| Swipe down (a third of the surface, mostly vertical) | Panel with Info, Audio, Subtitles tabs |
| Click up, or the up arrow on a TV remote, with the panel closed | Shows the transport bar, as a swipe up does (owner, 2026-11-19) |
| Click down, or the down arrow on a TV remote (HDMI-CEC) | The same panel, as in Apple's player (owner, 2026-11-19) |
| Swipe up (a quarter of the surface, mostly vertical) starting while the panel's tabs are focused | Close the panel; read from the touch surface by a pan recognizer on the window while the panel is open (owner, 2026-11-16) |
| Click up, or the up arrow on a TV remote, starting while the panel's tabs are focused | Close the panel. Read when the press begins, by a recognizer on the window, so an up press from a panel button only moves focus to the tabs (owner, 2026-11-19) |
| Menu / Back | Close panel, else leave the player (calls `finish()`) |
| Select while the "Skipped commercials" banner shows | Undo (Go Back) |
| Select while the Skip button is shown (prompt mode) | Skip |

The banner and the Skip button (M4-3) are drawn as focused buttons at the bottom right, above the
transport bar when it shows. They are not focusable: the remote's input view keeps focus, and
Select reaches them through `TransportModel.select()`. Play/Pause still pauses while they show.
Commercial breaks are yellow segments on the scrubber.

**Player screen** (M3-4, `Player/PlayerScreen.swift`). It makes its session on appear and starts it.
However it closes (Menu, the end of the recording, Close on the failure), it hands the session to
the episode page, which calls `AppModel.finishPlayback` and then reloads its own start points;
`onDisappear` also leaves, so a session is never released unfinished. Try Again on the failure
calls `retryPlayback` and starts the new session. Remote input comes through
`Player/RemoteInputView.swift`, a focusable UIKit view (SwiftUI cannot tell a touch-surface swipe
from a click or measure one): presses map to `select`, `playPause`, skips, `back`, (up) `showControls` and (down) `openPanel`; a horizontal
swipe to `scrub(by:)` in fractions of the view's width; a downward swipe opens the panel. It is
on screen only while the panel is closed, so focus moves into the panel (a segmented Info /
Audio / Subtitles picker; Menu closes it). `Player/NowPlaying.swift` publishes the title,
duration, elapsed time and rate to `MPNowPlayingInfoCenter` (again on a status change or a jump
of 2 s or more) and maps `MPRemoteCommandCenter`'s play, pause, toggle, skip (by the command's
own interval) and change-position commands to the model. Checked on the owner's Apple TV against
basement (2026-11-15): one Play/Pause press acts once. The screen calls `TransportModel.tick()` and
`NowPlaying.update()` from an `Observations` loop over the session's snapshot (M4-3), not from
`onChange`: SwiftUI drops `onChange` actions when the value changes several times in one frame, which
missed a `.playing` and left the controls up. A second `.task(id: bannerHidesAt)` wakes the model when
the skipped banner's undo window ends.

The transport bar shows elapsed and remaining time, a scrubber with commercial breaks drawn as
marked segments, and the title. It hides after 5 s of no input. Publish Now Playing info and
handle remote commands through `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`.

`VLCPlayerEngine` (`Player/VLCPlayerEngine.swift`) implements `PlayerEngine` over VLCKit as a thin
adapter around `PlayerEventMachine` (§5): VLC's events become inputs, the machine's commands become a
1-byte range GET on the stream URL (`Range: bytes=0-0`, total from `Content-Range`) or a reopen. It
exposes `videoView`, the `UIView` VLC draws into, for the player screen. The composition root makes
one per playback with `AppSettings.deinterlace` as saved at that moment. It is the only file that imports VLCKit
(`#if os(tvOS) import TVVLCKit #else import MobileVLCKit #endif`). It follows the engine rules in
section 5 and the findings in `docs/VLCKIT.md`, in particular:

- Every media gets the option `:demux=avformat`. VLC's own MPEG-TS demuxer cannot find the
  length of, or seek in, MythTV recordings over HTTP. `startAt` is passed as `:start-time=<s>`.
- Deinterlacing is the `bob` filter when `AppSettings.deinterlace` is true, and none otherwise.
  The app passes the setting to the engine's initialiser (one engine per playback), so
  `PlayerEngine` has no call for it. `yadif` and `yadif2x` drop frames on Apple TV HD.
- Track lists leave out VLC's "Disable" entry (id -1); `selectedSubtitleTrack = nil` sets -1.
- Caption size (M3-4). VLC draws CEA-608 captions about 5 % of the picture high, far too large
  on a TV. They are drawn in grid mode, where VLC pins `sub-text-scale` at 100, so the engines
  share one `VLCLibrary` made with `--freetype-rel-fontsize` (VLC reads it as a text height of
  100 / value percent, overriding the caption's own size): 2.5 % of the height at the system's
  default caption size (owner, 2026-11-15), times `MACaptionAppearanceGetRelativeCharacterSize`
  from Settings › Accessibility › Subtitles and Captioning, read when the first engine is made.

**VLCKit linking (licence requirement).** VLCKit/libVLC is LGPL. It must be linked
**dynamically**: a separate `.framework` embedded in the app bundle ("Embed & Sign"), never
merged into the app binary. Do not use a static VLCKit build. No Mythwatch source file other than
`VLCPlayerEngine` may import it, and no VLCKit source is copied into this repo. The exact VLCKit
version, where its source can be obtained, and the LGPL text go in `THIRD_PARTY_NOTICES.md` and
the in-app licences screen, with the libraries VLCKit bundles and their licences (M5-4).

The pinned build is **TVVLCKit 3.7.4**, libVLC 3.0.24, **built from source without libzvbi**
(owner, 2026-11-17: VideoLAN's binary carries zvbi's GPL-2-only code; `docs/VLCKIT.md` §1-2).
`Tools/build-vlckit.sh` builds it and installs it into the git-ignored `Vendor/`; the project
embeds `Vendor/TVVLCKit.xcframework`. Run the script once after cloning, before building the app.
Do not go back to a prebuilt TVVLCKit that contains zvbi. The iPhone app (§11) embeds
`Vendor/MobileVLCKit.xcframework`, built the same way by `Tools/build-vlckit.sh ios` (M6-6,
2026-11-21: arm64 only, iOS 15.0 minimum); VideoLAN's prebuilt MobileVLCKit, which carries zvbi,
is no longer fetched (`Tools/fetch-vlckit.sh` was removed).

`Info.plist` additions: `NSAppTransportSecurity > NSAllowsLocalNetworking = true`,
`NSLocalNetworkUsageDescription`, `NSBonjourServices = ["_mythbackend._tcp"]`.

## 8. Test support (`MythwatchTestSupport`)

| Fake | Behaviour |
| --- | --- |
| `FixtureTransport` | Maps method + path (+ optional query match) to a canned response or `BackendError`; records every request; an unmatched request throws `.unreachable` whose message includes the full URL (rules below) |
| `FakeRecordingsService`, `FakePlaybackStateService`, `FakeMarkupService`, `FakeMediaLocator` | In-memory state (one shared `FakeBackendStore`), call log, per-call injectable error, optional suspension point to test in-flight behaviour (rules below; the synchronous `FakeMediaLocator` has the call log only) |
| `FakeBackendAdapter`, `FakeAdapterFactory` | Bundle of the four fakes over one store, settable `version` and `capabilities`, `liveTV` / `videoLibrary` nil by default; the factory has a configurable `supports` closure and records each `makeAdapter` call in `makeRequests` |
| `FakePlayerEngine` | Records calls; `emit(_ snapshot:)` drives the stream; `seek` updates position immediately |
| `TestClock` | `@MainActor` class: `now` is a `@MainActor () -> ContinuousClock.Instant`; `advance(by:)` moves it. The origin is one `ContinuousClock.now` reading taken at `init` (the type has no public initialiser); nothing else reads real time |
| `InMemorySettingsStore`, `FakeBackendDiscovery` | Settings kept in memory with `saveCount`, `loadCount` and `saved`; discovery driven by `push(_:)` (rules below) |
| `Recording.fixture(...)` | Builder with defaults for every field |
| `DemoBackend` | `@MainActor` builder of a whole `AppModel` over the fakes with an invented library (series over two seasons, a film, a show without season numbers, watched and part-watched recordings), for the app's UI tests and screenshots (§7 "UI tests"). `appModel(backendSaved:scenario:)`; `Scenario` is `.normal` (the default), `.emptyLibrary` (no recordings), `.unreachableAtLaunch` (the first connect's probe fails with `.unreachable`, every later one works) or `.outage` (once an episode page asks for a position, its first two position fetches fail with `.unreachable`, then the next library fetch fails once; after that everything answers). Its engine is a `FakePlayerEngine` that also reports each recording's length (from the stream URL), and the film "The Long Voyage" has three commercial breaks, one around its resume point, so resuming it skips a break at once (M4-3 UI test). A seek to a recording's length ends playback (`.ended`), as a real engine does (M5-1 UI test). Its probe stubs are the only probe paths outside `MythwatchBackend` and the tests |
| `FixtureLoader` | `data(named:in:subdirectory:)` and `decode(_:named:in:subdirectory:)` read a file from a `Bundle` the caller passes (its own `Bundle.module`). A `named` without an extension means `.json`; a name with one (`not-found.html`) is used as given. A missing or unreadable file throws `FixtureError` whose description names the file |

### `FakePlayerEngine` rules

Tests of the fake live in `MythwatchPlaybackTests`, which depends on `MythwatchTestSupport`.

- **Call log.** `calls` is every call in order as an `Equatable` enum: `.load(url:startAt:)`, `.play`,
  `.pause`, `.seek(to:)`, `.stop`, `.selectAudioTrack(id?)`, `.selectSubtitleTrack(id?)`. Setting a
  selected track logs a call (even to the same value); setting `audioTracks` / `subtitleTracks` does not.
- **Snapshots.** `snapshot` starts as `.idle`, position 0, no duration, rate 0. `emit(_:)` sets it and
  delivers it, always, even when equal to the current value (a real engine repeats positions). Convenience
  emitters, each building on the current snapshot and emitting: `advancePlayback(by:)` (adds to the position
  only while `.playing`; otherwise nothing and no emission), `setStatus(_:)`, `setPosition(_:)`,
  `setDuration(_:)`, `emitEnded()` (status `.ended`, rate 0, position = duration when known),
  `emitFailed(_:)` (status `.failed(message)`, rate 0).
- **Automatic responses** (`automaticResponses`, default true); each one emits: `load` gives `.loading`
  at `startAt ?? 0`, rate 0, duration kept; `play` gives `.playing`, rate 1; `pause` gives `.paused`,
  rate 0; `seek(to:)` sets the position immediately (no clamping, status unchanged); `stop` gives
  `.idle`, position 0, rate 0, duration kept. With `automaticResponses = false` calls are only logged and
  nothing changes or is emitted: the test drives every snapshot (a slow load, a stale position after a seek).
- **Stream.** `snapshots` is one `AsyncStream` created in `init`; every read returns it, so two
  consumers would split the elements. It is unbounded and delivers every emission from the start of the
  fake's life, including ones made before the consumer began reading; it does not start with the current
  value. `finish()` ends it once buffered elements are read; emits after `finish()` update `snapshot`
  but are not delivered. It also ends when the fake is deallocated, releasing a waiting consumer; a
  cancelled consumer's loop ends. No continuation leaks.
- **Hand-off.** `await engine.waitUntilDelivered()` returns when the consumer has taken everything emitted
  and its loop has come back asking for the next element, so the loop body has finished for the last
  snapshot. It returns at once if nothing was emitted, ends on cancellation, and is signalled by
  continuations, never polled. It is for one consumer that has started reading: with no consumer
  and something emitted it waits until cancelled. A consumer whose task was cancelled outside
  `next()` (for example `PlaybackSession` cancelling its own loop when it finishes on `.ended`)
  never asks for another element, so the hand-off is not signalled; the session tests then call
  `finish()` on the fake and await the session's loop instead.
- Everything is `@MainActor`; the queue lives in a small `Mutex`-guarded `Sendable` class so `deinit`
  can end the stream.

### `FixtureTransport` rules

- It is a `final class` made `Sendable` by a `Mutex` (from `Synchronization`, available on every
  declared platform), not an actor, so tests register stubs and read the log synchronously.
  It cannot import `Testing`, so failure is a thrown error plus a record: an unmatched request
  throws `BackendError.unreachable("FixtureTransport: no route for GET <full URL>")` and is
  also kept in `unmatchedRequests`, so a test can assert it is empty even if production code
  swallowed the error.
- `requests` holds every request in arrival order, matched or not.
- Stubs: `stub(_ method, path:, query:, response:)`, the same with `status:headers:body:` (String or
  Data), and `stub(_ method, path:, query:, failure:)`.
- A route matches when the method is equal, the path equals the request URL's path exactly, and
  every `query` item is present in the request with an equal value. Extra request items are
  allowed and order is ignored. An empty `query` matches any query string.
- Several matches: the route with the most query items wins. On a tie the route registered first
  wins.

### Service fake rules

- **Shape.** The async fakes are `final class`es made `Sendable` by a `Mutex`, not actors, so a test
  configures and inspects them synchronously (`fake.calls`, `fake.failNext(...)`, `fake.suspend(...)`).
  Only the service calls and `waitForParked` are awaited. The log, injection and suspension live in
  `FakeCallRecorder` and are exposed on each fake through the `FakeCallControls` protocol.
- **State.** The four fakes of one adapter share a `FakeBackendStore` (`add(_:resumePosition:bookmark:commercialBreaks:)`,
  `recording(id:)`, `allRecordings`, `setCommercialBreaks(_:for:)`). `hasResumePosition` and `hasBookmark`
  are derived from the stored positions, whatever flags a recording was added with. List order is
  insertion order.
- **Write semantics (docs/BACKEND-V35.md).** A write to an unknown id throws `.rejected("no such recording")`;
  reading an unknown id's position gives nil, its breaks `[]`, and `recording(id:)` throws `.notFound`.
  `delete` is asynchronous on a real backend, so the fake sets `deletePending`: `allRecordings()` then skips the
  recording and `recording(id:)` still returns it. `setResumePosition` / `setBookmark` store a position; nil
  and zero clear it; a negative position throws `.http(status: 400, message: nil)`. (The conformance suite
  never writes, so none of this is checked by it.)
- **Call log.** `calls` is every call in arrival order as an `Equatable` enum
  (`FakeRecordingsService.Call.setWatched(true, id)`, `.delete(id, allowRerecord: false)`, ...), including calls
  that failed or are parked. Each `Call` has a `method` (its `Call.Method` case, no arguments).
- **Error injection.** `failNext(_ error, on: method = nil)` makes the next call (of that method, or any) throw
  once; several `failNext` calls queue. `failAlways(_:on:)` makes every such call throw until
  `clearFailures()`, which clears both kinds. A one-shot error is used before a persistent one. A failing call is
  logged, has no effect and never parks.
- **Suspension.** `suspend(method = nil)` parks every later call of that method (any when nil) until
  `stopSuspending()`; `suspendNext(method = nil)` parks only the next one. A parked call has been logged but has
  not yet changed anything. `parked` lists the parked calls, oldest first. `try await waitForParked(n = 1, of: method = nil)`
  returns once at least n are parked (at once if they already are); it is signalled by the fake, not polled.
  `release(_ parked, throwing: error = nil)`, `releaseNext(of:throwing:)` and `releaseAll(throwing:)` resume
  parked calls, in any order, normally or by throwing; each returns false if nothing was parked. Cancelling
  a parked call's task removes it from `parked` and throws `CancellationError` (no continuation leaks, a
  call whose task is already cancelled never parks); cancelling a waiter ends `waitForParked` with `CancellationError`.
- **`FakeMediaLocator`** builds `<baseURL path>/fake/stream/<id>`, `/fake/preview/<id>?width=` and
  `/fake/artwork/<kind>?locator=&width=` under its `baseURL` (default `http://fake-backend:6544`), so URLs are
  absolute and deterministic.
- **`InMemorySettingsStore`** starts with the given value (defaults when omitted; not counted as a save).
- **`FakeBackendDiscovery`**: `push(_ list)` delivers to every open stream. Each `discover()` returns its own
  unbounded stream that starts with the latest pushed list, if any, so a second call does not steal from the first.
  A dropped stream is forgotten (`activeStreamCount`); `finish()` and `deinit` end all streams, and `discover()`
  after `finish()` returns a finished stream. `discoverCount` counts calls.

## 9. Testing rules

- Test first. A task is done when its listed tests exist, were seen to fail, and now pass.
- `cd MythwatchKit && swift test` must finish in under 10 s and touch no network, no disk outside
  the bundle's fixtures, and no real clock (`Task.sleep` is banned in tests). A suite that waits
  on suspension points may carry Swift Testing's `.timeLimit(.minutes(1))` as a deadlock guard:
  it never affects a passing run and only turns a hang in broken code into a failure.
- **Adapter conformance suite:** `AdapterConformance` in `MythwatchTestSupport` is a set of
  behaviour checks written against `BackendAdapter` plus a small `ConformanceScenario` protocol
  that each adapter's test target implements to supply fixtures. Every adapter must pass it.
  Details in section 9.1.

### 9.1 Adapter conformance suite

The suite is version-neutral: it names no endpoint path or wire key, and knows an adapter only
through `BackendAdapter` and the domain ports. It never calls a write method (`setWatched`,
`delete`, `setResumePosition`, `setBookmark`); **write behaviour is outside the suite for now**,
so an adapter that advertises a write capability whose method is still a stub is not in violation.

```swift
public protocol ConformanceScenario: Sendable {
    var connection: BackendConnection { get }              // media URLs must lie under its baseURL
    func makeAdapter() async throws -> any BackendAdapter  // fresh adapter over canned data; once per check
    var absentID: RecordingID { get }                      // not listed; recording(id:) must throw .notFound
    var idWithBreaks: RecordingID { get }                  // has at least one commercial break
    var idWithoutStoredPosition: RecordingID { get }       // no resume position and no bookmark
    var idWithResumePosition: RecordingID? { get }         // has a resume position; nil if the data has none
    var idWithBookmark: RecordingID? { get }               // has a bookmark; nil if the data has none
}

public enum AdapterConformance {
    public enum Check: String, CaseIterable, Sendable, Codable {
        case listIDsAreUnique, listOrderIsStable, recordingByIDEqualsListedValue,
             unknownIDThrowsNotFound, commercialBreaksAreWellFormed, positionIsNilWhenNoneStored,
             mediaURLsAreUnderBaseURL, capabilitiesMatchOptionalServices
        public func violations(in scenario: any ConformanceScenario) async -> [String]  // empty = pass
    }
    public static func isAbsolute(_ url: URL) -> Bool
    public static func isURL(_ url: URL, under base: URL) -> Bool
    public static func breakViolations(_ spans: [(start: Duration, end: Duration)]) -> [String]
}
```

A scenario's data must list at least two recordings, and every listed id must be fetchable with
`recording(id:)`; a list shorter than two is reported as a violation by every check that reads
the list, so a check cannot pass on data too thin to tell anything apart.

**Reporting without `Testing`.** `MythwatchTestSupport` cannot import `Testing` (section 8), so a
check does not assert: it returns its violations as plain-English messages naming the call, the
id and the values involved. Anything that throws inside a check (including `makeAdapter`) becomes a
violation, never an escaping error. Each adapter's test target runs the whole suite with one
parameterised test over `allCases`:

```swift
@Test(arguments: AdapterConformance.Check.allCases)
func passes(_ check: AdapterConformance.Check) async {
    let violations = await check.violations(in: MyScenario())   // `try` if its init throws
    #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
}
```

Each check is a separate test case, reported under its case name. A new case added to `Check`
runs in every adapter's test target without an edit there; targets must iterate `allCases`, never
a hand-picked list. One check can be re-run alone from Xcode's test navigator (the argument is
`Codable`, so its test case has a stable id) or by calling `violations(in:)`; `swift test --filter`
(Swift 6.4.2) cannot select a single argument, only the whole test, which runs in milliseconds.

**The checks.**

| Check | Passes when |
| --- | --- |
| `listIDsAreUnique` | `allRecordings()` lists no id twice |
| `listOrderIsStable` | two `allRecordings()` calls on the same adapter list the same ids in the same order (no particular order is required) |
| `recordingByIDEqualsListedValue` | for every listed recording, `recording(id:)` returns a value `==` to the listed one (every field of `Recording`; a mismatch is reported field by field). Exception: for a listed recording carrying `recordingInProgress`, `flags` may differ and every other field must still be equal, because a backend may report in-use state only in the list (docs/BACKEND-V35.md, "A recording in progress") |
| `unknownIDThrowsNotFound` | `absentID` is not listed and `recording(id: absentID)` throws exactly `BackendError.notFound` |
| `commercialBreaksAreWellFormed` | for every listed id and `idWithBreaks`, `commercialBreaks(for:)` satisfies `breakViolations` (below), and `idWithBreaks` has at least one break |
| `positionIsNilWhenNoneStored` | `resumePosition(for:)` and `bookmark(for:)` both return nil for `idWithoutStoredPosition`; each returns a duration above zero for `idWithResumePosition` / `idWithBookmark` when the scenario names one |
| `mediaURLsAreUnderBaseURL` | for every listed recording and widths 1, 320 and 4096, `streamURL`, `previewImageURL` and `artworkURL` of every artwork reference are absolute and under the connection's base URL. `artworkURL` may return nil |
| `capabilitiesMatchOptionalServices` | `.liveTV ∈ capabilities` ⇔ `liveTV != nil`, and `.videoLibrary ∈ capabilities` ⇔ `videoLibrary != nil` |

Definitions:

- **Absolute:** the `URL` has no `baseURL` and has a non-empty scheme and host of its own.
- **Under the base URL:** absolute, with the same scheme and host as the base (compared
  case-insensitively) and the same port, where an absent port means 80 for `http` and 443 for
  `https`; and the path (percent-encoded) equals the base's path or continues it after a `/`,
  with trailing slashes on the base path ignored and an empty base path admitting every path. So
  `http://backendx:6544/`, `http://backend.evil:6544/`, `http://backend:6544@evil/`,
  `https://backend:6544/` and `http://backend:65440/` are not under `http://backend:6544`, and
  `/mythtv/x` is not under a base path `/myth`.
- **Well-formed breaks** (`breakViolations`): each range is non-empty (`start < end`); ranges are
  sorted by `start`; each starts at or after the previous one's `end` (touching is allowed,
  overlapping is not). `TimeRange` cannot hold an empty range, so that part is tested on raw spans.
- **Capabilities:** only the two capabilities with an optional service are checked. The others
  (`.recordings`, `.resumePosition`, `.bookmarks`, `.commercialBreaks`, `.deleteRecording`,
  `.login`) belong to non-optional services or to the transport and are not checked by the suite.

**Adopting it.** An adapter's test target (which depends on `MythwatchTestSupport`) adds a type
conforming to `ConformanceScenario` that builds its adapter over its own canned data (v35:
`V35ConformanceScenario`, a `FixtureTransport` answering from the committed fixtures) and the
parameterised test above. `FakeBackendAdapter` has the same in `MythwatchFeaturesTests` (added in M2-3; it passed unchanged).

**The suite can fail.** `MythBackendV35Tests` holds, for each check, deliberately broken adapters
(the v35 adapter with one service or property replaced) and asserts the check reports them:
duplicate ids, unstable order, a fetched value differing from the listed one, an unknown id that
returns a value or throws another error, overlapping, unsorted and missing breaks, a stored
position where none is, a missing stored position, stream, preview and artwork URLs on another
host or relative, and capabilities disagreeing with the optional services in both directions.
When a check is added, add its broken-adapter test there too.
- **Live tests:** tagged `.live`, skipped unless the environment variable
  `MYTHWATCH_LIVE_BACKEND` is set. Read-only endpoints only.
- **Write tests against a real backend** are manual, on a recording the owner nominates, and are
  listed in `TASKS.md`.

## 10. Later features and where they attach

| Feature | Attaches at |
| --- | --- |
| Another backend version | New `MythBackendVNN` target + registry line (section 4) |
| Backend login | `RequestAuthorizer` + `.login` capability + a Settings section |
| Live TV | `LiveTVService` port, `.liveTV` capability, a new tab; `PlayerEngine` already handles a URL |
| Videos library | `VideoLibraryService` port, `.videoLibrary` capability, a new tab; `PlaybackSession` needs its state/markup ports implemented for videos |
| AVPlayer for H.264/HEVC | Second `PlayerEngine`; `makeEngine` chooses by `VideoTraits` |
| Cut lists | `MarkupService.cutList(for:)`; feed into `CommercialSkipper` as non-undoable ranges |
| Top Shelf extension | Reads `Library.continueWatching` via an app group |
| iPhone app | Second app over the same `MythwatchKit`; see section 11 |

## 11. The iPhone app

The owner wants an iPhone version (2026-11-14) and asked for it to be planned and started on
2026-11-21 (Milestone 6). The tvOS release must not be made harder by it. The intended shape: a second app (or a second
destination of the same app target; decide when it is built) with its own SwiftUI views for
touch, sharing all of `MythwatchKit` and the VLC engine.

Rules that apply now:

- **`MythwatchKit` stays platform-neutral.** `Package.swift` declares iOS 26 alongside tvOS 26.
  No package target may import UIKit, TVUIKit or SwiftUI, or use an API marked unavailable on iOS.
  Check with `xcodebuild -scheme MythwatchKit-Package -destination 'generic/platform=iOS' build`
  (run from `MythwatchKit/`) whenever a task adds a new framework import to the package.
- **View models describe intent, not the remote.** Names and state in `MythwatchFeatures` and
  `MythwatchPlayback` must not assume the Siri Remote or the focus engine: `seek(to:)`,
  `skipForward()`, "scrub preview / commit / cancel", not "swipe" or "click". Mapping inputs to
  those calls (section 7, "Player controls") belongs to the tvOS views.
- **The VLCKit choice must cover iOS.** The distribution picked in M0-3 must also ship an iOS
  build of the same version with the same API, dynamically linked. A tvOS-only build is rejected.
- **`VLCPlayerEngine` uses nothing tvOS-only.** It is shared by both apps.

**Layout (M6-1, 2026-11-21).** One Xcode project, two app targets: `Mythwatch` (tvOS) and
`MythwatchPhone` (iOS 26, iPhone and iPad), each with its own UI test target and scheme.
Files that build for both live in `Mythwatch/Common/`, a synchronised folder that is a member of
both targets: the composition root, `VLCPlayerEngine`, `NowPlaying`, `Labels`, `ArtworkImage`,
`DeleteChoices`, `WatchMark`, `AboutInfo`. A file moves into `Common/` only when it builds unchanged on both platforms;
screens stay per platform. `VLCPlayerEngine` picks `TVVLCKit` or `MobileVLCKit` with `#if os(tvOS)`.
*Why not a package target for the engine* (what this section said before): VLCKit is fetched or
built into the git-ignored `Vendor/`, so a package `binaryTarget` pointing at it would make
`swift test` fail in CI and on any clone that has not run `Tools/build-vlckit.sh`, and the
package would no longer be "no VLCKit" (§2). A shared app folder keeps the package untouched.
The iOS app uses the same bundle id as the tvOS app, `com.daleemartin.Mythwatch` (one App Store
record, universal purchase; confirmed by the owner, 2026-11-21). No playback while the phone is
locked (owner, 2026-11-21): no background-audio mode; the player pauses on `.background`.

**iPhone screens (M6-3).** The same screens and models as §7, laid out for touch: Root
(Onboarding, or a tab bar with Recordings and Settings); Recordings with pull to refresh, both
shelves as horizontal rows of 240-point cards and the shows as an adaptive grid (posters 104-180
points wide); Show as a plain list with the fanart and title on top, a segmented season picker
for up to three seasons and a menu above that, and per episode a swipe to the left for Delete, a
swipe to the right for Mark Watched / Unwatched, and the same two in the context menu; Episode
detail as one scrolling column with full-width start buttons and Delete, the synopsis last;
Onboarding and Settings as forms; Licences as selectable text. Delete dialogs follow §7 but are
alerts, not confirmation dialogs: on iPhone, iOS 26 draws a confirmation dialog as a popover
without its cancel button, so Cancel and Keep would be hidden. Messages and banners follow §7. Same accessibility identifiers as the tvOS screens, so UI tests read alike.

**iPhone player (M6-4).** Full-screen VLC picture under our controls, in any orientation. A tap
on the picture is `toggleControls()`. Controls: Close and the titles at the top with a "more"
button that opens the panel; skip back, play/pause and skip forward in the middle (numbered skip
symbols when SF Symbols has one for the step); the scrubber with break segments and the times at
the bottom. Dragging anywhere along the scrubber is `scrub(to:)` for the finger's place, lifting
commits. VoiceOver adjusts the scrubber by the skip steps. The commercial banner's Go Back / Skip
Commercials are real buttons, above the bar. The panel (Info with Set Bookmark Here, Audio,
Subtitles) is a sheet with medium and large detents; Done or a swipe down is `closePanel()`. The
status bar and home indicator hide with the controls. The player calls `leftForeground()` on
`.background` and detaches Now Playing then, so nothing on the lock screen can start playback
(owner, 2026-11-21: nothing plays while locked); it attaches again on `.active`. It finishes and
offers delete as on tvOS. **Audio after an interruption** (M6-7): on iOS, `VLCPlayerEngine`
notes an audio-session interruption or a move to the background, and its next `play()`
re-selects the current audio track so VLC restarts its audio output (VLC 3 stays silent
otherwise). Captions use the tvOS size (2.5 % of the picture height); small on a phone, and the
owner is fine with that.

Milestone 6 in `docs/TASKS.md` holds the iPhone tasks.

Known work the iPhone app will add, none of it scheduled:

- Touch layouts for every screen and touch player controls; compact-width versions of the shelves.
- App lifecycle: iOS suspends a backgrounded app, so the player must pause (which saves the
  position, section 5.2) when the scene leaves the foreground. tvOS has the same need less often.
- Lock-screen and Control Centre controls: the same Now Playing and remote-command code as tvOS,
  which should then move out of the tvOS views into shared code.
- Away from home: `NSAllowsLocalNetworking` only permits plain HTTP to local addresses. The
  phone app works on the home network or over a VPN into it; reaching a backend by a public
  host name would need HTTPS in front of the backend and is out of scope until asked for.
- Things phone users expect that VLCKit does not give for free: AirPlay video, Picture in
  Picture, and downloads for offline viewing. Each is a separate decision when the app is planned.
