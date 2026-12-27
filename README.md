# Mythwatch

A native Apple TV app for watching recordings from a [MythTV](https://www.mythtv.org) backend.

Mythwatch talks to the backend's HTTP services API. You can browse your recordings by show and
season, pick up where you left off, skip commercials, and mark recordings watched or delete them.
Resume points, bookmarks and watched flags are saved on the backend, so mythfrontend sees the same
state.

- Continue Watching and Recently Recorded shelves, a grid of shows, and a page for each show and
  episode.
- Playback through VLCKit, with skip, scrub, resume, play from bookmark, audio and subtitle
  tracks, and optional deinterlacing for 1080i recordings.
- Commercial skipping from MythTV's commercial flags: skip automatically with a Go Back option
  (the default), show a Skip button, or turn it off.
- Finds the backend on your network by Bonjour, or you can type its address.
- VoiceOver labels, Reduce Motion and large text are supported.

An iPhone and iPad version is being built in the same project (the **MythwatchPhone** scheme;
`docs/TASKS.md` Milestone 6). It has the same screens and player, laid out for touch, and has been
tried on one iPhone against the owner's backend; not yet on a real iPad.

## Try the beta

The Apple TV app is in public beta on TestFlight:
**[Join the Mythwatch beta](https://testflight.apple.com/join/1ptqmM5v)**.

1. On your Apple TV, install **TestFlight** from the App Store.
2. Open the link above on an iPhone or iPad signed in to the same Apple Account, and accept the
   invitation in TestFlight there.
3. Back on the Apple TV, open TestFlight and install Mythwatch.
4. Open Mythwatch and enter your backend's address, or pick it from the list if it was found on
   your network.

You need a MythTV v35 or v36 backend on your home network. Without one, choose **Try the Demo**
on the first screen to look around with sample recordings.

To report a problem, use **Send Feedback** in TestFlight, or
[open an issue](https://github.com/DaleEMartin/mythwatch/issues). The iPhone and iPad version
isn't on TestFlight yet.

## Requirements

- An Apple TV running **tvOS 26** or later.
- A **MythTV v35 or v36** backend reachable from the Apple TV (the services API, port 6544 by
  default). v36 has passed the read-only checks against a real v36.0 backend, but hasn't been tried from the app yet.
  Other MythTV versions are refused with a message saying so; see "Adding a backend version".
- To build: a Mac with **Xcode 27** (Swift 6 language mode). Package tests run on macOS 15 or
  later.

## What has been tested

Mythwatch is a personal project, built for and tested against one setup. It may well work more
widely, but this is all that has been tried:

- **Backend:** MythTV **v35.0** and **v36.0** on **Debian**: a single master backend whose services API has no
  password.
- **Recordings:** over-the-air ATSC recordings, all **MPEG-2** (1080i, AC-3 audio) in `.ts` and
  `.mpg` files. VLCKit should also play H.264 and HEVC recordings, but none have been tried.
- **Apple TV:** an **Apple TV HD** (the oldest model tvOS 26 runs on) with tvOS 26.6, and the
  tvOS simulator. Not tried on an Apple TV 4K.

Not supported: MythTV versions other than v35 and v36 (refused with a message saying so), backends
that ask for a password (including v36 with its API login setting `APIAuthReqd` turned on), Live TV, and the Videos library.

## Building

VLCKit is not kept in git. Build it once after cloning; the script builds VideoLAN's VLCKit
3.7.4 from source, without the one library that has a GPL-only part (libzvbi), and puts it in
`Vendor/`. It needs only Xcode and the network, and takes roughly 15 minutes on a fast Mac:

```
Tools/build-vlckit.sh            # tvOS framework into Vendor/
Tools/build-vlckit.sh ios        # iOS framework, for the iPhone app
```

Then open `Mythwatch/Mythwatch.xcodeproj`, choose the **Mythwatch** scheme, and run it on the
Apple TV simulator or, after choosing your signing team, on an Apple TV. On first launch the app
lists the backends it found on the network; choose one or type its address.

`docs/VLCKIT.md` explains the choice of VLCKit and the pinned version.

## Testing

```
cd MythwatchKit && swift test                      # all package tests; must stay under 10 s
cd MythwatchKit && swift test --filter <Name>      # one suite or test
Tools/check-deps.sh                                # the dependency rule between targets
xcodebuild -project Mythwatch/Mythwatch.xcodeproj -scheme Mythwatch \
  -destination 'platform=tvOS Simulator,name=Apple TV' test          # app build and UI tests
xcodebuild -project Mythwatch/Mythwatch.xcodeproj -scheme MythwatchPhone \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test      # the iPhone app
```

Package tests use fakes and recorded fixtures only: no network, no real clock. The UI tests run
the app on an invented demo library (the `-MythwatchFakes` launch argument), so they need no
backend either.

Optional tests against a real backend send **GET requests only**:

```
MYTHWATCH_LIVE_BACKEND=http://mybackend:6544 swift test --filter Live
```

A backend is usually someone's working DVR. Do not point anything that writes (watched,
position, bookmark, delete) at one you do not own.

## How it is built

The app target is SwiftUI with no logic beyond layout, focus and navigation. Everything else is in
the `MythwatchKit` Swift package:

| Target | What it holds |
| --- | --- |
| `MythwatchDomain` | Recordings, shows, positions and the service protocols ("ports") |
| `MythwatchBackend` | The HTTP transport, version probe, and the adapter registry |
| `MythBackendV35` | The MythTV v35 adapter, which also serves v36: the only code that knows v35 endpoints and JSON |
| `MythwatchPlayback` | Playback sessions, resume, and commercial skipping, over a `PlayerEngine` |
| `MythwatchFeatures` | View models and the app's composition |
| `MythwatchTestSupport` | Fakes, fixtures, the demo backend, and the adapter conformance suite |

`docs/SPEC.md` is the specification, `docs/BACKEND-V35.md` the v35 wire contract, and
`docs/TASKS.md` the task list.

## Adding a backend version

MythTV's services API changes between versions, so each version gets its own adapter behind the
same protocols. The app asks the backend for its version and picks the first registered adapter
that supports it.

1. Add a package target `MythBackendVNN` that depends on `MythwatchBackend` and
   `MythwatchDomain` only.
2. Implement `BackendAdapterFactory` and the ports (`RecordingsService`, `PlaybackStateService`,
   `MarkupService`, `MediaLocator`). Start from a copy of the nearest version.
3. Capture fixtures from a live backend of that version with `Tools/capture-fixtures.sh` (GET
   requests only), and write that version's wire contract alongside `docs/BACKEND-V35.md`.
4. Make the shared adapter conformance suite (`AdapterConformance`, SPEC §9.1) pass for the new
   adapter.
5. Register the factory in `Mythwatch/Common/App/Composition.swift`, add the product to both
   app targets, and add the target to the dependency table in SPEC §2 and `Tools/check-deps.sh`.

The full recipe, step by step, is in `docs/ADDING-A-BACKEND-VERSION.md`.

## Bug reports and contributions

Bug reports are welcome: open an issue and give your MythTV version, the backend's operating
system, your Apple TV model and tvOS version, and the recording's format if it is about playback.
Because only the setup above has been tested, reports from other setups are especially useful,
but there is no promise of a fix.

Pull requests are welcome too. Please keep them small and open an issue first for anything
bigger than a fix. Run `swift test` in `MythwatchKit` and `Tools/check-deps.sh` before sending,
and add tests for what you change; `docs/SPEC.md` describes how the code fits together.

## Privacy

Mythwatch collects nothing and talks only to your own MythTV server. See `PRIVACY.md`.

## Licence

Mythwatch is MIT-licensed (see `LICENSE`). It contains no code from MythTV.

The app embeds VideoLAN's VLCKit, which is under the GNU LGPL and contains other open-source
libraries. `THIRD_PARTY_NOTICES.md` lists them with their licences and
where to get their source; the app shows the same text under Settings › About › Licences.

The app icon and Top Shelf images (Medusa in blue-blocker glasses) were drawn for this project
and are under the same MIT licence.

## Working files

Mythwatch was built with AI coding agents working from a written spec. The spec and the agents'
working files are kept in the repository as a record of how it was made:

- `docs/SPEC.md`, `docs/BACKEND-V35.md` and `docs/VLCKIT.md` describe the design, the v35 wire
  contract and the player choice. They are the documents to read if you want to change the code.
- `docs/TASKS.md`, `docs/ORCHESTRATION.md` and `CLAUDE.md` are the task list, the progress log
  and the rules the agents followed. "The owner" in them is the project's author.
