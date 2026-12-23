import Foundation
import MythBackendV35
import MythwatchBackend
import MythwatchDemo
import MythwatchFeatures
#if DEBUG
import MythwatchTestSupport
#endif

/// The composition root (SPEC 6.3, 7): the one place concrete types are chosen.
enum Composition {
    static func makeAppModel(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppModel {
        #if DEBUG
        if arguments.contains("-MythwatchFakes") {
            // M5-3: what goes wrong in the demo, for the resilience UI tests.
            let scenario: DemoBackend.Scenario =
                arguments.contains("-MythwatchFakesEmpty") ? .emptyLibrary
                : arguments.contains("-MythwatchFakesUnreachable") ? .unreachableAtLaunch
                : arguments.contains("-MythwatchFakesOutage") ? .outage
                : .normal
            return DemoBackend.appModel(
                backendSaved: arguments.contains("-MythwatchFakesBackendSaved"), scenario: scenario)
        }
        #endif
        var registry = AdapterRegistry()
        registry.register(V35AdapterFactory())
        let settings = UserDefaultsSettingsStore()
        return AppModel(
            settings: settings,
            connector: BackendConnector(registry: registry, transport: URLSessionTransport(), builtIn: demo()),
            // One engine per playback, with the deinterlace setting as saved at that moment (SPEC 7).
            makeEngine: { VLCPlayerEngine(deinterlace: settings.load().deinterlace) },
            discovery: BonjourBackendDiscovery.onLocalNetwork(),
            now: { ContinuousClock.now })
    }

    /// The built-in demo over the bundled clip (SPEC 7 "Demo"), new at each launch so it starts
    /// over. Nil if the media is missing from the bundle, and then the demo is not offered.
    private static func demo() -> BuiltInDemo? {
        guard let clip = Bundle.main.url(forResource: "demo-clip", withExtension: "mp4") else { return nil }
        let stills = (1...4).compactMap { Bundle.main.url(forResource: "demo-still-\($0)", withExtension: "jpg") }
        guard !stills.isEmpty else { return nil }
        return BuiltInDemo(media: DemoMedia(clip: clip, stills: stills, clipLength: .seconds(90)), now: Date())
    }
}

