import AppKit
import Foundation
import KeynoteCompanionCore
import ServiceManagement

/// Ties the presentation bridge (Keynote or PowerPoint), the trigger rules and the Companion server together.
/// Lives on the main thread: timers, network callbacks and bridge callbacks all arrive there.
final class AppModel: ObservableObject {
    struct FiredTrigger: Identifiable {
        let id = UUID()
        let date: Date
        let trigger: Trigger
    }

    @Published private(set) var state = SlideState(snapshot: .notRunning)
    @Published private(set) var appError: String?
    /// The app being followed: the one whose slides Companion sees and controls.
    @Published private(set) var activeApp: PresentationApp
    @Published private(set) var clientCount = 0
    @Published private(set) var serverStatus = "Starting"
    @Published private(set) var recentTriggers: [FiredTrigger] = []
    /// Version of a newer GitHub release, once a check has found one. Shown in the menu, and
    /// installed only when the user clicks it there.
    @Published private(set) var availableUpdate: String?
    @Published private(set) var installingUpdate = false
    @Published private(set) var updateError: String?

    @Published var port: Int {
        didSet { defaults.set(port, forKey: Keys.port) }
    }
    @Published var allowRemote: Bool {
        didSet {
            defaults.set(allowRemote, forKey: Keys.allowRemote)
            restartServer()
        }
    }
    @Published var token: String {
        didSet { defaults.set(token, forKey: Keys.token) }
    }
    @Published var appChoice: AppChoice {
        didSet {
            defaults.set(appChoice.rawValue, forKey: Keys.appChoice)
            // An app that is no longer read must not be picked on an old reading.
            readings.removeAll()
            readErrors.removeAll()
            poll()
        }
    }
    @Published var fireOnBackward: Bool {
        didSet {
            defaults.set(fireOnBackward, forKey: Keys.fireOnBackward)
            engine.options.fireOnBackward = fireOnBackward
        }
    }
    @Published var fireWhenNotPresenting: Bool {
        didSet {
            defaults.set(fireWhenNotPresenting, forKey: Keys.fireWhenNotPresenting)
            engine.options.fireWhenNotPresenting = fireWhenNotPresenting
        }
    }
    /// Menu UI state: the port field's text before Apply, and whether Settings is expanded.
    @Published var portText = ""
    @Published var showSettings = false

    @Published var openAtLogin: Bool {
        didSet { setOpenAtLogin(openAtLogin) }
    }

    let version: String
    private let defaults = UserDefaults.standard
    private let bridge = PresentationBridge()
    /// Whichever of Keynote and PowerPoint was most recently brought to the front.
    private var lastFrontmost: PresentationApp?
    private var activationObserver: NSObjectProtocol?
    private let server: CompanionServer
    private var engine: TriggerEngine
    private var pollTimer: Timer?
    /// Apps with a read in flight, and the latest answer from each.
    private var reading: Set<PresentationApp> = []
    private var readings: [PresentationApp: KeynoteSnapshot] = [:]
    private var readErrors: [PresentationApp: Error] = [:]

    private enum Keys {
        static let port = "port"
        static let allowRemote = "allowRemote"
        static let token = "token"
        static let appChoice = "appChoice"
        static let lastApp = "lastApp"
        static let fireOnBackward = "fireOnBackward"
        static let fireWhenNotPresenting = "fireWhenNotPresenting"
    }

    /// About 7 readings a second.
    static let pollInterval: TimeInterval = 0.15
    static let updateCheckInterval: TimeInterval = 6 * 60 * 60

    init() {
        defaults.register(defaults: [
            Keys.port: Int(defaultPort),
            Keys.allowRemote: true,
            Keys.token: "",
            Keys.appChoice: AppChoice.automatic.rawValue,
            Keys.lastApp: PresentationApp.keynote.rawValue,
            Keys.fireOnBackward: false,
            Keys.fireWhenNotPresenting: false,
        ])
        version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        port = defaults.integer(forKey: Keys.port)
        allowRemote = defaults.bool(forKey: Keys.allowRemote)
        token = defaults.string(forKey: Keys.token) ?? ""
        // Locals, not self: Swift forbids reading self's properties before all are initialised.
        let choice = AppChoice(rawValue: defaults.string(forKey: Keys.appChoice) ?? "") ?? .automatic
        let lastApp = PresentationApp(rawValue: defaults.string(forKey: Keys.lastApp) ?? "") ?? .keynote
        let startApp = choice.fixed ?? lastApp
        appChoice = choice
        activeApp = startApp
        state = SlideState(snapshot: KeynoteSnapshot(app: startApp))
        lastFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            .flatMap(PresentationApp.init(bundleID:))
        fireOnBackward = defaults.bool(forKey: Keys.fireOnBackward)
        fireWhenNotPresenting = defaults.bool(forKey: Keys.fireWhenNotPresenting)
        openAtLogin = SMAppService.mainApp.status == .enabled
        engine = TriggerEngine(
            options: TriggerOptions(
                fireOnBackward: defaults.bool(forKey: Keys.fireOnBackward),
                fireWhenNotPresenting: defaults.bool(forKey: Keys.fireWhenNotPresenting)))
        server = CompanionServer(appVersion: version)

        server.currentState = { [weak self] in self?.state }
        server.token = { [weak self] in self?.token ?? "" }
        server.onClientsChanged = { [weak self] n in self?.clientCount = n }
        server.onStatus = { [weak self] s in self?.serverStatus = s }
        server.onCommand = { [weak self] command, client in
            self?.handle(command, from: client)
        }
        restartServer()

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let id = app?.bundleIdentifier, let presentationApp = PresentationApp(bundleID: id) {
                self?.lastFrontmost = presentationApp
            }
        }

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(timer, forMode: .common)  // keep polling while the menu is open
        pollTimer = timer
        poll()

        Timer.scheduledTimer(withTimeInterval: Self.updateCheckInterval, repeats: true) { [weak self] _ in
            self?.checkForUpdate()
        }
        checkForUpdate()
    }

    /// The menu's install click: download, verify, replace this app, relaunch.
    func installUpdate() {
        guard let update = availableUpdate, !installingUpdate else { return }
        installingUpdate = true
        updateError = nil
        let bundle = Bundle.main.bundleURL
        Updater.install(from: UpdateCheck.downloadURL(forVersion: update), replacing: bundle) { [weak self] error in
            do {
                if let error { throw error }
                try Updater.relaunch(bundle)
            } catch {
                self?.installingUpdate = false
                self?.updateError = error.localizedDescription
            }
        }
    }

    private func checkForUpdate() {
        let current = version
        URLSession.shared.dataTask(with: UpdateCheck.latestReleaseAPI) { [weak self] data, _, _ in
            // Failures stay silent: show machines are often offline, and the next check tries again.
            guard let data, let newer = UpdateCheck.newerVersion(inLatestRelease: data, than: current)
            else { return }
            DispatchQueue.main.async { self?.availableUpdate = newer }
        }.resume()
    }

    func restartServer() {
        let clamped = UInt16(clamping: max(port, 0))
        server.start(.init(port: clamped, allowRemote: allowRemote))
    }

    /// Commands from the menu go through the same path as Companion's.
    func send(_ command: Command) {
        handle(command, from: nil)
    }

    private func handle(_ command: Command, from client: ClientConnection?) {
        if command == .refresh {
            client?.send(WireCodec.line(state))
            return
        }
        bridge.perform(command, on: activeApp) { [weak self] result in
            if case .failure(let error) = result {
                self?.appError = error.localizedDescription
            }
            self?.poll()
        }
    }

    private func poll() {
        // Automatic mode reads both apps, to see which one is presenting. Each app is read on its
        // own, so one that does not answer never holds up the other.
        let apps = appChoice.fixed.map { [$0] } ?? PresentationApp.allCases
        for app in apps where !reading.contains(app) {
            reading.insert(app)
            bridge.read(app) { [weak self] result in
                guard let self else { return }
                self.reading.remove(app)
                switch result {
                case .success(let snapshot):
                    self.readings[app] = snapshot
                    self.readErrors[app] = nil
                case .failure(let error):
                    self.readErrors[app] = error
                    // It is open but did not answer. Keep its last reading; with none, count it
                    // as open, so that the picker can still follow it and its error is shown.
                    if self.readings[app]?.keynoteRunning != true {
                        self.readings[app] = KeynoteSnapshot(app: app, keynoteRunning: true)
                    }
                }
                self.follow()
            }
        }
    }

    /// Picks the app to follow from the latest readings and publishes its state.
    private func follow() {
        let app = SourcePicker.pick(
            appChoice, readings: readings, lastFrontmost: lastFrontmost, current: activeApp)
        if app != activeApp {
            activeApp = app
            defaults.set(app.rawValue, forKey: Keys.lastApp)
        }
        if let error = readErrors[app] {
            appError = error.localizedDescription
            // Commands go to this app and it is open, so clients must not be left with the
            // other app's state, or told that it is closed.
            if state.app != app || !state.keynoteRunning {
                ingest(readings[app] ?? KeynoteSnapshot(app: app, keynoteRunning: true))
            }
        } else if let snapshot = readings[app] {
            appError = nil
            ingest(snapshot)
        }
    }

    private func ingest(_ snapshot: KeynoteSnapshot) {
        let update = engine.ingest(snapshot)
        if let newState = update.state {
            state = newState
            server.broadcast(newState)
        }
        guard !update.triggers.isEmpty else { return }
        let now = Date()
        for trigger in update.triggers {
            server.broadcast(trigger)
        }
        recentTriggers = (update.triggers.reversed().map { FiredTrigger(date: now, trigger: $0) }
            + recentTriggers).prefix(8).map { $0 }
    }

    private func setOpenAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        guard on != (service.status == .enabled) else { return }
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            appError = "Open at login: \(error.localizedDescription)"
        }
    }
}
