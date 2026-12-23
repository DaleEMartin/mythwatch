import Foundation
import MythwatchBackend
import MythwatchDomain
import MythwatchFeatures
import MythwatchTestSupport
import Testing

// The built-in demo on the setup screens and in AppModel (SPEC 6.4 "Demo rules").

private let tuned = AppSettings(
    backend: nil, commercialSkipMode: .off, skipForwardSeconds: 15, skipBackwardSeconds: 30,
    deinterlace: false, askBeforeDelete: false)

private func demoSession(_ demo: TestDemo) -> Loadable<BackendSession> {
    .loaded(BackendSession(info: demo.info, adapter: demo.adapter, adapterName: demo.name))
}

@MainActor
@Suite("Onboarding: Try the Demo")
struct OnboardingDemoTests {
    @Test func withoutABuiltInBackendTheDemoIsNotOfferedAndDoesNothing() async {
        let rig = SetupRig(saved: tuned)
        let model = rig.onboardingModel()
        #expect(!model.canTryDemo)
        await model.tryDemo()
        #expect(rig.reconnectCount == 0)
        #expect(rig.store.load() == tuned)
    }

    @Test func savesTheDemoKeepingEveryOtherSettingThenConnects() async {
        let demo = TestDemo()
        let rig = SetupRig(saved: tuned, demo: demo)
        rig.onReconnect = { rig.session = demoSession(demo) }
        let model = rig.onboardingModel()
        #expect(model.canTryDemo)

        await model.tryDemo()

        var expected = tuned
        expected.backend = TestDemo.connection
        #expect(rig.store.load() == expected)
        #expect(rig.savedBackendAtReconnect == [TestDemo.connection])
        #expect(model.connectState.value == demo.info)
        #expect(model.adapterName == "Demo")
    }

    @Test func aFailedDemoConnectSaysWhy() async {
        let rig = SetupRig(demo: TestDemo())
        rig.onReconnect = { rig.session = .failed(.unexpected) }
        let model = rig.onboardingModel()
        await model.tryDemo()
        #expect(model.connectState.message == .unexpected)
    }

    @Test func theDemoIsNotOfferedWhileConnecting() async {
        let rig = SetupRig(demo: TestDemo())
        let model = rig.onboardingModel()
        var release: CheckedContinuation<Void, Never>?
        rig.onReconnect = { await withCheckedContinuation { release = $0 } }
        let connecting = Task { await model.tryDemo() }
        await waitUntil(model) { $0.isConnecting }
        #expect(!model.canTryDemo)
        await model.tryDemo()  // ignored
        #expect(rig.reconnectCount == 1)
        release?.resume()
        await connecting.value
    }
}

@MainActor
@Suite("Settings: Leave the Demo")
struct SettingsDemoTests {
    @Test func knowsWhenTheSavedBackendIsTheDemo() {
        var inDemo = tuned
        inDemo.backend = TestDemo.connection
        #expect(SetupRig(saved: inDemo, demo: TestDemo()).settingsModel().isDemo)

        var real = tuned
        real.backend = savedBackend
        #expect(!SetupRig(saved: real, demo: TestDemo()).settingsModel().isDemo)
        #expect(!SetupRig(saved: tuned, demo: TestDemo()).settingsModel().isDemo)
    }

    @Test func leavingClearsTheBackendKeepingEveryOtherSettingThenConnects() async {
        var inDemo = tuned
        inDemo.backend = TestDemo.connection
        let rig = SetupRig(saved: inDemo, demo: TestDemo())
        let model = rig.settingsModel()

        await model.leaveDemo()

        #expect(rig.store.load() == tuned)
        #expect(rig.savedBackendAtReconnect == [nil])
        #expect(!model.isDemo)
    }

    @Test func leavingWhenNotInTheDemoDoesNothing() async {
        var real = tuned
        real.backend = savedBackend
        let rig = SetupRig(saved: real, demo: TestDemo())
        let model = rig.settingsModel()
        await model.leaveDemo()
        #expect(rig.store.load() == real)
        #expect(rig.reconnectCount == 0)
    }

    /// Unsaved edits to the playback settings are kept when the demo is left.
    @Test func leavingKeepsPlaybackEditsMadeOnTheScreen() async {
        var inDemo = tuned
        inDemo.backend = TestDemo.connection
        let rig = SetupRig(saved: inDemo, demo: TestDemo())
        let model = rig.settingsModel()
        model.skipForwardSeconds = 30
        await model.leaveDemo()
        #expect(rig.store.load().skipForwardSeconds == 30)
        #expect(rig.store.load().backend == nil)
    }
}

@MainActor
@Suite("AppModel: in the demo")
struct AppModelDemoTests {
    private func appModel(saved: BackendConnection?, demo: TestDemo) -> AppModel {
        var registry = AdapterRegistry()
        registry.register(FakeAdapterFactory())
        let transport = FixtureTransport()
        transport.stub(.get, path: "/Myth/GetBackendInfo", body: #"{"BackendInfo": {"Build": {"Version": "v35.0"}}}"#)
        return AppModel(
            settings: InMemorySettingsStore(AppSettings(backend: saved)),
            connector: BackendConnector(registry: registry, transport: transport, builtIn: demo),
            makeEngine: { FakePlayerEngine() },
            discovery: FakeBackendDiscovery(),
            now: TestClock().now)
    }

    @Test func isDemoOnlyWhileConnectedToTheDemo() async {
        let demo = TestDemo()
        let inDemo = appModel(saved: TestDemo.connection, demo: demo)
        #expect(!inDemo.isDemo)
        await inDemo.connect()
        #expect(inDemo.isDemo)
        #expect(inDemo.session.value?.adapterName == "Demo")

        let real = appModel(saved: savedBackend, demo: demo)
        await real.connect()
        #expect(real.session.value != nil)
        #expect(!real.isDemo)
    }
}
