import Foundation
import Network

// Ein Gerät im Tailnet, wie es `tailscale status --json` meldet.
struct TailscalePeer: Equatable {
    let name: String        // MagicDNS-Name ohne Tailnet, sonst Hostname
    let dnsName: String?    // vollständiger MagicDNS-Name ohne Punkt am Ende
    let ip: String?         // Tailscale-IPv4
    let online: Bool
    let exitNodeOption: Bool
    let isExitNode: Bool

    init?(_ json: [String: Any]) {
        let dns = (json["DNSName"] as? String).map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        let host = json["HostName"] as? String
        guard let name = dns.flatMap({ $0.split(separator: ".").first.map(String.init) }) ?? host, !name.isEmpty else { return nil }
        self.name = name
        dnsName = (dns?.isEmpty ?? true) ? nil : dns
        ip = (json["TailscaleIPs"] as? [String])?.first { $0.contains(".") }
        online = json["Online"] as? Bool ?? false
        exitNodeOption = json["ExitNodeOption"] as? Bool ?? false
        isExitNode = json["ExitNode"] as? Bool ?? false
    }
}

struct TailscaleStatus: Equatable {
    enum State { case running, stopped, needsLogin, starting, unknown }
    // Ampel für die Menüleiste: alles in Ordnung, Hinweis, keine Verbindung.
    enum Level { case ok, warning, bad }

    let state: State
    let tailnet: String?
    let selfName: String?
    let selfIP: String?
    let peers: [TailscalePeer]
    let selfOnline: Bool
    let health: [String]    // Warnungen, die Tailscale selbst meldet

    // Gründe, warum trotz Verbindung nicht alles in Ordnung ist.
    var warnings: [String] {
        guard connected else { return [] }
        var result = health
        if !selfOnline { result.insert("Keine Verbindung zum Tailscale-Server", at: 0) }
        if let exit = exitNode, !exit.online { result.insert("Exit-Node \(exit.name) ist offline", at: 0) }
        return result
    }

    var level: Level {
        switch state {
        case .running: return warnings.isEmpty ? .ok : .warning
        case .starting, .unknown: return .warning
        case .stopped, .needsLogin: return .bad
        }
    }

    var connected: Bool { state == .running }
    var exitNode: TailscalePeer? { peers.first { $0.isExitNode } }

    static func jsonObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let json = object as? [String: Any] else {
            throw NSError(domain: "HotspotStatus", code: 1, userInfo: [NSLocalizedDescriptionKey: "Kein JSON-Objekt, sondern \(type(of: object))"])
        }
        return json
    }

    init?(json data: Data) {
        guard let json = try? Self.jsonObject(data) else { return nil }
        switch json["BackendState"] as? String {
        case "Running": state = .running
        case "Stopped": state = .stopped
        case "NeedsLogin", "NeedsMachineAuth": state = .needsLogin
        case "Starting": state = .starting
        default: state = .unknown
        }
        tailnet = (json["CurrentTailnet"] as? [String: Any])?["Name"] as? String
        let me = (json["Self"] as? [String: Any]).flatMap(TailscalePeer.init)
        selfName = me?.name
        selfIP = me?.ip
        // Fehlt die Angabe (ältere Versionen), gilt der Mac als online.
        selfOnline = (json["Self"] as? [String: Any])?["Online"] as? Bool ?? true
        health = (json["Health"] as? [String] ?? []).filter { !$0.isEmpty }
        // Online zuerst, dann alphabetisch.
        peers = ((json["Peer"] as? [String: Any])?.values ?? [String: Any]().values)
            .compactMap { ($0 as? [String: Any]).flatMap(TailscalePeer.init) }
            .sorted { ($0.online ? 0 : 1, $0.name.lowercased()) < ($1.online ? 0 : 1, $1.name.lowercased()) }
    }
}

// Entscheidet, ob Tailscale nach einem Neustart des Macs wieder verbunden werden soll.
// Beim Hochfahren wird Tailscale direkt nach dem ersten Verbinden wieder abgeschaltet
// (WantRunning=false, 22.12.2026 bei zwei Neustarts, nach 49 s und nach 4 s; sehr
// wahrscheinlich von der Tailscale-App 1.106.4 selbst, Grund unbekannt).
// Gemerkt wird deshalb, ob Tailscale vor dem Neustart verbunden war. Wer selbst trennt,
// bleibt getrennt, auch nach dem Neustart.
struct TailscaleRestore: Equatable {
    static let maxAttempts = 3
    var enabled: Bool
    private(set) var wanted: Bool       // zuletzt gewollt verbunden
    private(set) var session: String?   // Systemstart, für den das geklärt ist
    private(set) var attempts = 0
    private let current: String

    init(enabled: Bool, wanted: Bool, session: String?, current: String) {
        self.enabled = enabled
        self.wanted = wanted
        // Beim allerersten Start ist kein früherer Zustand bekannt.
        self.session = session ?? current
        self.current = current
    }

    // Ob nach diesem Systemstart noch auf eine Verbindung gewartet wird.
    var waiting: Bool { enabled && wanted && session != current && attempts < Self.maxAttempts }

    // Wertet einen gemeldeten Zustand aus. true: jetzt verbinden.
    mutating func observe(_ state: TailscaleStatus.State, online: Bool) -> Bool {
        switch state {
        case .running:
            wanted = true
            session = current
        case .stopped:
            if session == current || !wanted || !enabled {
                wanted = false
                session = current
            } else if online && waiting {
                attempts += 1
                return true
            }
        case .needsLogin, .starting, .unknown:
            break
        }
        return false
    }

    // Der Benutzer hat in dieser App getrennt.
    mutating func userDisconnected() {
        wanted = false
        session = current
    }

    // Kennung des laufenden Systemstarts; ändert sich nur durch einen Neustart.
    static var bootSession: String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }
}

// Liest Tailscale über dessen Kommandozeile aus und steuert es.
// Abgefragt wird beim Öffnen des Menüs, nach eigenen Befehlen, beim Aufwachen und
// wenn macOS eine Änderung der Netzwerkwege meldet (Verbinden, Trennen oder ein
// Exit-Node-Wechsel ändert das Routing). Warnungen und ein Exit-Node, der offline
// geht, ändern keine Wege; dafür fragt polls zusätzlich alle 30 s, solange das
// Symbol sichtbar ist. Sonst könnte die Ampel veraltet Grün zeigen.
final class Tailscale {
    // App-Store- und Standalone-App enthalten die Kommandozeile im App-Bundle.
    static let candidates = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    let cli: String?
    init(cli: String? = Tailscale.candidates.first { FileManager.default.isExecutableFile(atPath: $0) }) { self.cli = cli }
    var isInstalled: Bool { cli != nil }
    // Wird auf dem Main-Thread aufgerufen, wenn eine Abfrage etwas Neues ergeben hat.
    var onChange: (() -> Void)?
    private(set) var status: TailscaleStatus?
    // Meldung der letzten fehlgeschlagenen Abfrage, für das Menü.
    private(set) var lastError: String?
    // Ob schon eine Abfrage abgeschlossen ist; vorher ist „nicht erreichbar“ falsch.
    private(set) var hasAnswered = false
    private var refreshing = false
    private var pending = false
    private let pathMonitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "HotspotStatus.tailscale")

    // Wiederverbinden nach einem Neustart; nil = aus dem Spiel (z. B. in Tests).
    var restore: TailscaleRestore? {
        didSet {
            guard restore != oldValue else { return }
            updateTimer()
            if let restore = restore { onRestoreChange?(restore) }
        }
    }
    var onRestoreChange: ((TailscaleRestore) -> Void)?
    // Meldung des letzten gescheiterten Versuchs, für das Menü.
    private(set) var restoreError: String?
    private var restoring = false
    // Die Abfrage direkt nach dem eigenen Befehl ist kein neuer Anlass für einen Versuch;
    // sonst wären bei einem kurzen Aussetzer alle Versuche in Millisekunden verbraucht.
    private var checksOwnAttempt = false
    private var online = false

    private func restoreIfNeeded(_ state: TailscaleStatus.State) {
        guard !restoring, var next = restore else { return }
        let ownCheck = checksOwnAttempt
        checksOwnAttempt = false
        if ownCheck && state == .stopped { return }
        let connect = next.observe(state, online: online)
        restore = next
        if state == .running { restoreError = nil }
        guard connect else { return }
        restoring = true
        NSLog("Tailscale ist nach dem Neustart aus, war davor aber verbunden: Verbinde (Versuch %d).", next.attempts)
        command(["up"]) { [weak self] error in
            guard let self = self else { return }
            self.restoring = false
            self.checksOwnAttempt = true
            self.restoreError = error
            if let error = error { NSLog("Automatisches Verbinden fehlgeschlagen: %@", error) }
            self.onChange?()
        }
    }

    func start() {
        guard isInstalled else { return }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.online = path.status == .satisfied
                self?.refresh()
            }
        }
        pathMonitor.start(queue: queue)
        refresh()
    }

    func stop() {
        pathMonitor.cancel()
        onRestoreChange = nil
        restore = nil
        polls = false
    }

    private var timer: Timer?
    var polls = false {
        didSet { updateTimer() }
    }

    // Läuft, solange das Symbol sichtbar ist oder nach einem Neustart noch auf die
    // Verbindung gewartet wird: Dass Tailscale sich abschaltet, meldet macOS nicht.
    private func updateTimer() {
        let needed = isInstalled && (polls || restore?.waiting == true)
        guard needed != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard needed else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // Fragt den Status ab. Kommt während einer Abfrage ein neuer Anlass, wird danach
    // genau einmal erneut abgefragt, statt Anlässe zu verwerfen oder zu stapeln.
    func refresh() {
        guard let cli = cli else { return }
        guard !refreshing else { pending = true; return }
        refreshing = true
        queue.async {
            let result = Self.run(cli, ["status", "--json"])
            let status = result.output.flatMap { TailscaleStatus(json: $0) }
            let error: String? = status != nil ? nil
                : result.output == nil ? (result.error.isEmpty ? "Tailscale hat ohne Meldung abgebrochen." : result.error)
                : Self.describeUnexpected(result.output ?? Data(), stderr: result.error)
            if let error = error { NSLog("Tailscale-Abfrage fehlgeschlagen: %@", error) }
            DispatchQueue.main.async {
                self.refreshing = false
                let changed = !self.hasAnswered || status != self.status || error != self.lastError
                self.status = status
                self.lastError = error
                self.hasAnswered = true
                if changed { self.onChange?() }
                if let state = status?.state { self.restoreIfNeeded(state) }
                if self.pending {
                    self.pending = false
                    self.refresh()
                }
            }
        }
    }

    // Beschreibt eine unlesbare Antwort für das Menü, damit der Grund sichtbar ist.
    private static func describeUnexpected(_ data: Data, stderr: String) -> String {
        var lines = ["Unerwartete Antwort von Tailscale (\(data.count) Bytes)."]
        do { _ = try TailscaleStatus.jsonObject(data) } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
            lines.append(detail)
        }
        let start = String(decoding: data.prefix(60), as: UTF8.self)
            .replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\t", with: " ")
        lines.append("Beginn: " + (start.isEmpty ? "(leer)" : start))
        if !stderr.isEmpty { lines.append("Meldung: " + stderr.replacingOccurrences(of: "\n", with: " ")) }
        return lines.joined(separator: "\n")
    }

    func connect(_ completion: @escaping (String?) -> Void) { command(["up"], completion) }
    func disconnect(_ completion: @escaping (String?) -> Void) {
        restore?.userDisconnected()
        command(["down"], completion)
    }
    // Leere IP schaltet den Exit-Node ab.
    func setExitNode(_ ip: String?, _ completion: @escaping (String?) -> Void) {
        command(["set", "--exit-node=" + (ip ?? "")], completion)
    }

    // Führt einen Befehl aus, fragt danach den Status ab und meldet eine Fehlermeldung oder nil.
    private func command(_ args: [String], _ completion: @escaping (String?) -> Void) {
        guard let cli = cli else { completion("Tailscale ist nicht installiert."); return }
        queue.async {
            let result = Self.run(cli, args)
            DispatchQueue.main.async {
                completion(result.output == nil ? (result.error.isEmpty ? "Unbekannter Fehler" : result.error) : nil)
                self.refresh()
            }
        }
    }

    // Längste Wartezeit auf eine Antwort von Tailscale. Kein Ersatz für eine Ursache,
    // sondern die Grenze, ab der die App den Aufruf als gescheitert meldet statt ewig zu warten.
    private static let timeout: TimeInterval = 10

    // Ausgaben gehen in temporäre Dateien statt in Pipes: Gewartet wird nur auf das Ende
    // des Prozesses. Bei Pipes könnte ein von Tailscale gestarteter Hilfsprozess die
    // Ausgabe offen halten, dann käme das Dateiende nie und die Abfrage hinge für immer.
    static func run(_ path: String, _ args: [String]) -> (output: Data?, error: String) {
        let directory = FileManager.default.temporaryDirectory
        let id = UUID().uuidString
        let outURL = directory.appendingPathComponent("hotspotstatus-tailscale-\(id).out")
        let errURL = directory.appendingPathComponent("hotspotstatus-tailscale-\(id).err")
        defer {
            try? FileManager.default.removeItem(at: outURL)
            try? FileManager.default.removeItem(at: errURL)
        }
        guard FileManager.default.createFile(atPath: outURL.path, contents: nil),
              FileManager.default.createFile(atPath: errURL.path, contents: nil),
              let outFile = try? FileHandle(forWritingTo: outURL),
              let errFile = try? FileHandle(forWritingTo: errURL) else {
            return (nil, "Temporäre Datei für Tailscale konnte nicht angelegt werden.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = outFile
        process.standardError = errFile
        process.standardInput = FileHandle.nullDevice
        // Die Tailscale-App entscheidet anhand der Umgebung, ob sie als App oder als
        // Kommandozeile läuft (aus dem Terminal z. B. über TERM oder SHLVL). Eine per Finder
        // oder Dock gestartete App hat beides nicht; Tailscale versucht dann, sich als
        // zweite App zu starten, meldet „Another instance is already running“ und endet
        // trotzdem mit Exitcode 0. TAILSCALE_BE_CLI erzwingt die Kommandozeile.
        var environment = ProcessInfo.processInfo.environment
        environment["TAILSCALE_BE_CLI"] = "1"
        process.environment = environment
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch {
            try? outFile.close(); try? errFile.close()
            return (nil, error.localizedDescription)
        }
        let timedOut = finished.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            finished.wait()
        }
        try? outFile.close()
        try? errFile.close()
        let data = (try? Data(contentsOf: outURL)) ?? Data()
        var message = (try? String(contentsOf: errURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if timedOut {
            message = "Tailscale hat nach \(Int(timeout)) s nicht geantwortet." + (message.isEmpty ? "" : "\n" + message)
            return (nil, message)
        }
        return process.terminationStatus == 0 ? (data, message) : (nil, message)
    }
}
