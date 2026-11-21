# Adding support for another MythTV version

The recipe an agent follows to make Mythwatch work with a MythTV backend version it does not
support yet. Today only **v35** is supported (`MythBackendV35`). Written 2026-11-21.

Read first, as for any task: `CLAUDE.md`, `docs/SPEC.md` §2 (dependency rule), §3 (domain and
ports), §4 (the backend seam) and §9.1 (adapter conformance suite), and `docs/BACKEND-V35.md`,
which is the worked example of everything this recipe produces.

## How version support works

- `BackendProbe` (in `MythwatchBackend`) asks any backend two version-neutral questions,
  `/Myth/GetBackendInfo` and `/Myth/GetHostName`, and parses the version into `BackendVersion`.
  These are the only MythTV calls allowed outside a version target (SPEC §2).
- `AdapterRegistry` picks the first registered `BackendAdapterFactory` whose
  `supports(_ version:)` is true. No match gives `BackendError.unsupportedVersion`, which the app
  shows as a plain message (`UserMessage`).
- A version target (`MythBackendVNN`) holds everything version-specific: endpoint paths, query
  parameters, JSON keys, DTOs, lenient decoding, mapping to domain types, and which capabilities
  it offers. Nothing outside it may contain those (SPEC §2, enforced in review and by
  `Tools/check-deps.sh` for imports).
- The rest of the app sees only the ports in `MythwatchDomain` (`RecordingsService`,
  `PlaybackStateService`, `MarkupService`, `MediaLocator`, optional `LiveTVService` /
  `VideoLibraryService`) and `BackendCapabilities`.

## Step 0: decide whether a new target is needed

Not every version needs its own adapter. Compare the new version's services API with v35 first.

1. In the MythTV checkout (`../mythtv`, read-only, GPL: read for behaviour, never copy code),
   diff the services between branches, for example:
   `git diff origin/fixes/35 origin/fixes/NN -- mythtv/programs/mythbackend/servicesv2`
   (use `master` for an unreleased version). `docs/BACKEND-V35.md`, "Known differences in later
   versions", lists what was already seen. **Do not switch the checkout's branch**; use
   `git diff` / `git show` against remote branches. (The owner's backend runs v35; its database
   schema must not be touched by anything here.)
2. List, for every call and JSON key `docs/BACKEND-V35.md` documents, whether it is unchanged,
   renamed, changed in shape or meaning, or gone.
3. Decide:
   - **Nothing the adapter uses changed** (only additions): widen
     `V35AdapterFactory.supports` to accept that major version, add a note to
     `BACKEND-V35.md`, and still do steps 3 (fixtures, if a backend of that version is
     available), 5 and 7 below for it. Rename nothing.
   - **Something the adapter uses changed**: a new target `MythBackendVNN`, steps 1-8.
   - Ask the owner when it is a judgement call; record the answer in the spec.

## Step 1: write the wire contract first

Create `docs/BACKEND-VNN.md` with the same sections as `BACKEND-V35.md`: endpoints and their
parameters, reply shapes, JSON keys and how each maps to a domain field, the write calls and
their replies, capabilities, error behaviour, and `[verify]` markers for every assumption a live
backend has not yet confirmed (each naming the step that will settle it). Mark what differs from
v35. This document, not the code, is what reviewers check the adapter against.

## Step 2: add the target

- `MythwatchKit/Package.swift`: a library product and target `MythBackendVNN` depending on
  `MythwatchBackend` and `MythwatchDomain` only, and a test target `MythBackendVNNTests`
  depending on it and `MythwatchTestSupport`, with `resources: [.copy("Fixtures")]`.
- `docs/SPEC.md` §2: add the target to the repository layout and the dependency table.
- `Tools/check-deps.sh`: add it to `allowed()` and `modules`, and in the app-target section
  treat it like `MythBackendV35` (only `App/Composition.swift` may import it). Prove the script
  rejects a forbidden import of the new module, then remove the probe.

## Step 3: capture fixtures (GET only)

- Run `Tools/capture-fixtures.sh <base-url> <out-dir>` against a backend of that version, with
  the raw output **outside** the repository. It sends GETs only. If the new version renamed a
  call the script uses, add the new version's calls to the script (keep v35's working).
- The live backend is someone's working DVR (CLAUDE.md rule 4). GETs are fine; never POST
  unless the owner has nominated a recording for that check.
- Sanitise before committing, exactly as `BACKEND-V35.md` "Fixtures" describes: host names to
  `backend`, no `Env`/`Log`, no `Cast`, no IP or MAC addresses, paths, user names or e-mail
  addresses; edit as text. Replace real programme and channel data with invented values (the
  repository is public; see `MythBackendV35Tests/Fixtures/README.md`).
- Add hand-edited copies for the cases a capture misses (the list in `BACKEND-V35.md`), and a
  `Fixtures/README.md` saying, for every file, whether it was captured or edited and from what.

## Step 4: implement the adapter, tests first

- Start from a **copy** of the nearest version's target. Do not share DTOs or mappers between
  version targets until three versions exist (SPEC §4); duplication is deliberate.
- Write the target's unit tests against the fixtures before the code: DTO decoding (including
  the lenient cases), the mapper (every row rule), each service's requests (path, query, method,
  body) and replies, error mapping. `MythBackendV35Tests` shows each kind.
- Implement `BackendAdapterFactory` (`name` such as `"MythTV vNN"`, `supports` true only for the
  versions this target was written for) and a `BackendAdapter` with the four services.
  Advertise only the capabilities that really work; a write the version cannot do is left out of
  `capabilities`, not stubbed.
- Writes (`setWatched`, resume position, bookmark, delete) are implemented with fixture tests
  only. Their live check waits for step 7.
- Keep the domain unchanged. If the new version cannot be expressed through the existing ports,
  stop and report: a port change is a spec change for the owner (CLAUDE.md rule 5).

## Step 5: pass the conformance suite

Add `MythBackendVNNTests/VNNConformanceTests.swift`: a `ConformanceScenario` over
`FixtureTransport` answering from the new fixtures (see `V35ConformanceTests.swift`; derive any
reply a fixture does not hold from a captured file, and say how in a comment), and run
`AdapterConformance` against it. Every check must pass unchanged. (`ConformanceCatchesTests`,
which proves each check can fail, patches the v35 adapter and is not version-specific; it needs
no copy.) Do not weaken a conformance check to make an adapter pass; if a check is wrong for every
version, fix it and the spec together.

## Step 6: register it in the app

- `Mythwatch/Common/App/Composition.swift`: `registry.register(VNNAdapterFactory())`. Order
  matters only if two factories accept the same version; they must not.
- Xcode project: add the `MythBackendVNN` package product to **both** app targets (`Mythwatch`
  and `MythwatchPhone`, `packageProductDependencies` and the Frameworks phase).
- The unsupported-version message (`UserMessage`) names only the backend's version, not the
  supported ones, so it needs no change.
- `README.md`: "Requirements" and "What has been tested" name the supported versions.

## Step 7: live checks

- Add `VNNLiveContractTests` (copy `V35LiveContractTests`): read-only, skipped unless
  `MYTHWATCH_LIVE_BACKEND` is set, run with
  `MYTHWATCH_LIVE_BACKEND=http://host:6544 swift test --filter Live`.
- Settle every `[verify]` marker a GET can settle; record the result in `BACKEND-VNN.md`.
- Writes: only with the owner present and a recording the owner nominated, and only to that
  recording (as M3-5 and M5-1 did with 3749, and M6-7 with 3774). Read the state back by GET
  after each write and leave the recording as the owner wants it.
- The app on a device or simulator against that backend: onboarding shows the detected version,
  the library loads, a recording plays, resume works.

## Step 8: finish

- `cd MythwatchKit && swift test` (all green, under 10 s), `Tools/check-deps.sh`, and both app
  schemes build (`Mythwatch`, `MythwatchPhone`).
- `docs/ORCHESTRATION.md` Status: what was built, which `[verify]` items were settled, what was
  sent to the live backend (every method, every recording id).
- One commit per step that leaves the tree green, or one for the task; spec changes in the same
  commit as the code that needs them.
- Report as CLAUDE.md "Task report" asks.

## Checklist

- [ ] Step 0 decision recorded (widen v35, or new target)
- [ ] `docs/BACKEND-VNN.md` written, differences from v35 marked, `[verify]` markers listed
- [ ] Target, test target, SPEC §2 table, `check-deps.sh` updated; forbidden import rejected
- [ ] Fixtures captured by GET, sanitised, invented programme data, edge-case copies, README
- [ ] Unit tests written first; adapter implemented; capabilities honest
- [ ] Conformance suite passes unchanged
- [ ] Registered in `Composition.swift`; product added to both app targets; README updated
- [ ] Live read-only suite passes; writes only on a nominated recording
- [ ] `swift test`, `check-deps.sh`, both app builds green; ORCHESTRATION status written
