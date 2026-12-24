import AppKit
import Foundation
import Network
import ServiceManagement
import CoreWLAN

struct Reading {
    let name: String
    let technology: String
    let bars: Int
    let battery: Int
    let charging: Bool
    let observed: Date
}

func runCommand(_ path: String, _ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
}

// Erkennt einen iPhone-Hotspot am DHCP-Paket der WLAN-Schnittstelle
// (meist en0, aber nicht auf jedem Mac). iPhone-Hotspots vergeben 172.20.10.x
// und senden den Gerätenamen als sname. macOS markiert sie außerdem als teuer;
// zusammen mit einem sname deckt das auch Hotspots mit anderer Adresse ab.
func hotspotName(interface: String, expensive: Bool) -> String? {
    guard let packet = runCommand("/usr/sbin/ipconfig", ["getpacket", interface]) else { return nil }
    return hotspotName(packet: packet, expensive: expensive)
}

// Wertet ein DHCP-Paket aus (eigene Funktion, damit sie ohne Netzwerk testbar ist).
func hotspotName(packet: String, expensive: Bool) -> String? {
    guard packet.contains("server_identifier (ip): 172.20.10.1") || expensive,
          // [ \t] statt \s: Bei leerem sname würde \s den Zeilenumbruch treffen und die nächste Zeile lesen.
          let range = packet.range(of: #"(?m)^sname[ \t]*=[ \t]*(.+?)[ \t]*$"#, options: .regularExpression) else { return nil }
    let name = String(packet[range]).replacingOccurrences(of: #"^sname[ \t]*=[ \t]*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
}

// DHCP-Name und Gerätename der Hotspot-API können verschieden geschrieben sein,
// z. B. „Timos-iPhone“ und „Timo’s iPhone“. Verglichen werden nur Buchstaben und Ziffern.
func normalizedDeviceName(_ name: String) -> String {
    let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    var scalars = String.UnicodeScalarView()
    scalars.append(contentsOf: folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    return String(scalars)
}

final class Monitor {
    // Wird mit jeder Geräteliste der privaten API aufgerufen.
    var onReadings: (([Reading]) -> Void)?
    private let bridge = HotspotBridge()
    func start() -> Bool {
        bridge.onDevices = { [weak self] devices in
            let readings = (devices ?? []).compactMap { device -> Reading? in
                guard let name = device["name"] as? String,
                      let tech = device["technology"] as? String,
                      let bars = device["bars"] as? Int,
                      let battery = device["battery"] as? Int else { return nil }
                return Reading(name: name, technology: tech == "cellular" ? "Mobilfunk" : tech,
                               bars: bars, battery: battery,
                               charging: (device["charging"] as? Bool) ?? false, observed: Date())
            }
            self?.onReadings?(readings)
        }
        return bridge.start()
    }
    func refresh() { bridge.refresh() }
    func stop() { bridge.stop() }
}

// Zählt den Datenverkehr der WLAN-Schnittstelle, solange ein Hotspot oder ein
// anderes als teuer markiertes Netz verbunden ist. Aktualisiert wird nur bei
// Ereignissen (Menü öffnen, Verbindungswechsel, Hotspot-Meldungen, Ruhezustand,
// Beenden), es gibt keinen eigenen Timer.
// Gespeichert wird pro Tag, so lassen sich Tag, Woche und Abrechnungsmonat
// (mit beliebigem Starttag) nachträglich berechnen, auch nach einer Änderung des Starttags.
final class DataUsage {
    enum Period: String, CaseIterable { case day, week, month }

    private let defaults: UserDefaults
    private static let daysKey = "usageDays"
    private static let keepDays = 70
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    private var days: [String: Int]
    private(set) var interface: String?
    private(set) var session: UInt64 = 0
    private var lastCounter: UInt64 = 0
    var isActive: Bool { interface != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        days = defaults.dictionary(forKey: Self.daysKey) as? [String: Int] ?? [:]
    }

    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    // Erster Tag des aktuellen Zeitraums. Der Monat beginnt am resetDay, begrenzt
    // auf die Länge des Monats (z. B. wird der 31. im Februar zum 28. oder 29.).
    static func periodStart(_ period: Period, resetDay: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch period {
        case .day:
            return today
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        case .month:
            var start = cycleStart(inMonthOf: today, resetDay: resetDay, calendar: calendar)
            if start > today {
                start = cycleStart(inMonthOf: calendar.date(byAdding: .month, value: -1, to: today) ?? today, resetDay: resetDay, calendar: calendar)
            }
            return start
        }
    }

    // Starttag des Abrechnungszeitraums im Monat des angegebenen Tages.
    private static func cycleStart(inMonthOf date: Date, resetDay: Int, calendar: Calendar) -> Date {
        guard let monthStart = calendar.dateInterval(of: .month, for: date)?.start,
              let length = calendar.range(of: .day, in: .month, for: date)?.count else { return date }
        return calendar.date(byAdding: .day, value: min(max(resetDay, 1), length) - 1, to: monthStart) ?? monthStart
    }

    func total(since start: Date) -> UInt64 {
        let first = Self.dayKey(start)
        return UInt64(days.reduce(0) { $1.key >= first ? $0 + max(0, $1.value) : $0 })
    }

    private static func counter(_ interface: String) -> UInt64? {
        var bytes: UInt64 = 0
        return HSInterfaceByteCount(interface, &bytes) ? bytes : nil
    }

    // Startet, verlängert oder beendet die Sitzung für die angegebene Schnittstelle.
    func update(meteredInterface: String?) {
        checkpoint()
        guard meteredInterface != interface else { return }
        session = 0
        interface = nil
        if let name = meteredInterface, let start = Self.counter(name) {
            interface = name
            lastCounter = start
        }
    }

    // Addiert den Verkehr seit dem letzten Stand zur Sitzung und zum heutigen Tag.
    func checkpoint() {
        guard let name = interface, let current = Self.counter(name) else { return }
        // Wird die Schnittstelle neu angelegt, beginnt der Zähler bei null.
        let delta = current >= lastCounter ? current - lastCounter : current
        lastCounter = current
        guard delta > 0 else { return }
        session += delta
        let now = Date()
        let today = Self.dayKey(now)
        days[today, default: 0] = Int(clamping: UInt64(max(0, days[today] ?? 0)) + delta)
        if let oldest = Calendar.current.date(byAdding: .day, value: -Self.keepDays, to: now) {
            let cutoff = Self.dayKey(oldest)
            days = days.filter { $0.key >= cutoff }
        }
        defaults.set(days, forKey: Self.daysKey)
    }
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate, CWEventDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let detail = NSMenuItem(title: "Suche Hotspot …", action: nil, keyEquivalent: "")
    private let monitor = Monitor()
    private var apiAvailable = true
    private let technologyItem = NSMenuItem(title: "5G/LTE anzeigen", action: #selector(toggleTechnology), keyEquivalent: "")
    private let signalItem = NSMenuItem(title: "Signalbalken anzeigen", action: #selector(toggleSignal), keyEquivalent: "")
    private let batteryItem = NSMenuItem(title: "Akku anzeigen", action: #selector(toggleBattery), keyEquivalent: "")
    private let wifiIconItem = NSMenuItem(title: "WLAN-Symbol anzeigen", action: #selector(toggleWiFiIcon), keyEquivalent: "")
    private let wifiMonitorItem = NSMenuItem(title: "WLAN-Überwachung aktivieren", action: #selector(toggleWiFiMonitor), keyEquivalent: "")
    private var showWiFiIcon = UserDefaults.standard.object(forKey: "showWiFiIcon") as? Bool ?? true
    private var monitorWiFi = UserDefaults.standard.object(forKey: "monitorWiFi") as? Bool ?? true
    private var wifiConnected = false
    private var wifiRSSI: Int?
    private var wifiTimer: Timer?
    private var isSleeping = false
    private let colorItem = NSMenuItem(title: "Farbige Signalbalken", action: #selector(toggleSignalColor), keyEquivalent: "")
    private let animateItem = NSMenuItem(title: "Balken animieren", action: #selector(toggleAnimateBars), keyEquivalent: "")
    private var animateBars = UserDefaults.standard.object(forKey: "animateBars") as? Bool ?? true
    // Rotes Lauflicht über die Balken: Abstand in Sekunden, 0 = aus.
    private var scanInterval = UserDefaults.standard.object(forKey: "scanInterval") as? Int ?? 0
    private var scanSearch = UserDefaults.standard.object(forKey: "scanSearch") as? Bool ?? true
    private let scanSearchItem = NSMenuItem(title: "Bei der Verbindungssuche", action: #selector(toggleScanSearch), keyEquivalent: "")
    private let scanItem = NSMenuItem(title: "Rotes Lauflicht", action: nil, keyEquivalent: "")
    private let scanMenu = NSMenu()
    private let statusView = StatusView()

    // Tailscale
    private enum TailscaleBar: String { case always, connected, exitNode, off }
    private let tailscale = Tailscale()
    private let tailscaleItem = NSMenuItem(title: "Tailscale", action: nil, keyEquivalent: "")
    private let tailscaleMenu = NSMenu()
    private var tailscaleBar = TailscaleBar(rawValue: UserDefaults.standard.string(forKey: "tailscaleBar") ?? "") ?? .always
    private var tailscaleMotion = TailscaleIconView.Motion(rawValue: UserDefaults.standard.string(forKey: "tailscaleMotion") ?? "") ?? .continuous
    // Art der zuletzt gezeigten Verbindung; animiert wird nur innerhalb derselben Verbindung.
    private var shownKind = ""
    private var showTechnology = UserDefaults.standard.object(forKey: "showTechnology") as? Bool ?? true
    private var showSignal = UserDefaults.standard.object(forKey: "showSignal") as? Bool ?? true
    private var showBattery = UserDefaults.standard.object(forKey: "showBattery") as? Bool ?? true
    private var colorSignal = UserDefaults.standard.object(forKey: "colorSignal") as? Bool ?? true
    private let launchItem = NSMenuItem(title: "Bei Anmeldung starten", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let pathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let pathQueue = DispatchQueue(label: "HotspotStatus.network")
    private var wifiInterface = "en0"
    private var pathExpensive = false
    private var connectedName: String?
    private var readings: [String: Reading] = [:]
    private var lastBatch: [String] = []
    private var checking = false
    private var recheck = false

    // Datenverbrauch
    private let usage = DataUsage()
    private let usageItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let usageTotalsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let usageOptionItem = NSMenuItem(title: "Im Menü anzeigen", action: #selector(toggleUsage), keyEquivalent: "")
    private let usageMenu = NSMenu()
    private let resetDayMenu = NSMenu()
    private let resetDayItem = NSMenuItem(title: "Monat beginnt am", action: nil, keyEquivalent: "")
    private var showUsage = UserDefaults.standard.object(forKey: "showUsage") as? Bool ?? true
    private var usagePeriod = DataUsage.Period(rawValue: UserDefaults.standard.string(forKey: "usagePeriod") ?? "") ?? .month
    private var usageResetDay = min(31, max(1, UserDefaults.standard.object(forKey: "usageResetDay") as? Int ?? 1))
    private static let periodTitles: [DataUsage.Period: String] = [.day: "Pro Tag", .week: "Pro Woche", .month: "Pro Monat"]
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        return formatter
    }()
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter
    }()

    private func updateVisibilityItems() {
        technologyItem.state = showTechnology ? .on : .off
        signalItem.state = showSignal ? .on : .off
        batteryItem.state = showBattery ? .on : .off
        colorItem.state = colorSignal ? .on : .off
        animateItem.state = animateBars ? .on : .off
        animateItem.isEnabled = showSignal
        scanItem.isEnabled = showSignal
        scanSearchItem.state = scanSearch ? .on : .off
        for option in scanMenu.items where option.action == #selector(selectScanInterval(_:)) { option.state = option.tag == scanInterval ? .on : .off }
        wifiIconItem.state = showWiFiIcon ? .on : .off
        wifiMonitorItem.state = monitorWiFi ? .on : .off
        // Mindestens ein Element muss sichtbar bleiben, damit das Menü erreichbar ist.
        technologyItem.isEnabled = !showTechnology || showSignal || showBattery
        signalItem.isEnabled = !showSignal || showTechnology || showBattery
        batteryItem.isEnabled = !showBattery || showTechnology || showSignal
        usageOptionItem.state = showUsage ? .on : .off
        for option in usageMenu.items where option.representedObject != nil {
            option.state = (option.representedObject as? String) == usagePeriod.rawValue ? .on : .off
        }
        for option in resetDayMenu.items { option.state = option.tag == usageResetDay ? .on : .off }
        // Der Starttag gilt nur für den Monatszeitraum.
        resetDayItem.isHidden = usagePeriod != .month
    }

    private func barsColor(_ bars: Int) -> NSColor {
        bars >= 3 ? .systemGreen : bars == 2 ? .systemOrange : .systemRed
    }

    // Setzt WLAN-Symbol, Text, Signalbalken, Akku und die VoiceOver-Beschriftung.
    // kind benennt die Verbindung; nur innerhalb derselben werden Balkenwechsel animiert.
    private func setStatus(kind: String, wifi: Bool = false, text: String?, bars: Int? = nil,
                           battery: Int? = nil, charging: Bool = false, searching: Bool = false, spoken: String) {
        let motionAllowed = !isSleeping && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let searching = searching && scanSearch && showSignal && motionAllowed
        // Nach der Suche füllen sich die Balken sichtbar, auch wenn die Verbindung neu ist.
        let animated = animateBars && (kind == shownKind || statusView.bars.searching || statusView.bars.arriving) && !isSleeping
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        shownKind = kind
        var batteryImage: NSImage?
        if showBattery, let battery = battery {
            let level = battery >= 88 ? 100 : battery >= 63 ? 75 : battery >= 38 ? 50 : battery >= 13 ? 25 : 0
            let symbol = charging ? "battery.100.bolt" : "battery.\(level)"
            let color: NSColor = charging ? .systemGreen : battery <= 25 ? .systemRed : battery <= 50 ? .systemOrange : .systemGreen
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Akku \(battery) Prozent") {
                batteryImage = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
                batteryImage?.isTemplate = false
            }
        }
        let color = colorSignal ? bars.map(barsColor) ?? .labelColor : .labelColor
        let tailscaleSymbol = tailscaleBarSymbol()
        item.length = statusView.show(tailscale: tailscaleSymbol.look, tailscaleMotion: motionAllowed ? tailscaleMotion : .off,
                                      wifi: wifi, text: searching ? nil : text, bars: bars, barsColor: color,
                                      animated: animated, searching: searching, battery: batteryImage)
        updateScan()
        item.button?.setAccessibilityLabel(([spoken] + [tailscaleSymbol.spoken].compactMap { $0 }).joined(separator: ", "))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Eigene Ansicht im Button: Balken lassen sich so einzeln animieren.
        if let button = item.button {
            button.title = ""
            button.image = nil
            statusView.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(statusView)
            NSLayoutConstraint.activate([
                statusView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                statusView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                statusView.topAnchor.constraint(equalTo: button.topAnchor),
                statusView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            ])
        }
        setStatus(kind: "idle", text: "ᶻz", spoken: "HotspotStatus, keine Verbindung")

        // Hauptmenü: Status, Datenverbrauch, Prüfen, Optionen, Über, Beenden.
        menu.addItem(detail)
        menu.addItem(usageItem)
        menu.addItem(usageTotalsItem)
        menu.addItem(.separator())
        let refresh = NSMenuItem(title: "Verbindung prüfen", action: #selector(checkNow), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        tailscaleItem.submenu = tailscaleMenu
        menu.addItem(tailscaleItem)
        tailscaleItem.isHidden = !tailscale.isInstalled
        menu.addItem(.separator())

        let options = NSMenu()
        for option in [technologyItem, signalItem, batteryItem, wifiIconItem] {
            option.target = self
            options.addItem(option)
        }
        options.addItem(.separator())
        colorItem.target = self
        options.addItem(colorItem)
        animateItem.target = self
        options.addItem(animateItem)
        scanSearchItem.target = self
        scanMenu.addItem(scanSearchItem)
        scanMenu.addItem(.separator())
        for (seconds, title) in [(0, "Sonst nie"), (15, "Alle 15 Sekunden"), (30, "Alle 30 Sekunden"), (60, "Jede Minute")] {
            let option = NSMenuItem(title: title, action: #selector(selectScanInterval(_:)), keyEquivalent: "")
            option.target = self
            option.tag = seconds
            scanMenu.addItem(option)
        }
        scanItem.submenu = scanMenu
        options.addItem(scanItem)
        options.addItem(.separator())
        wifiMonitorItem.target = self
        options.addItem(wifiMonitorItem)
        options.addItem(.separator())

        // Datenverbrauch: anzeigen, Zeitraum, Starttag des Monats.
        usageOptionItem.target = self
        usageMenu.addItem(usageOptionItem)
        usageMenu.addItem(.separator())
        for period in DataUsage.Period.allCases {
            let option = NSMenuItem(title: Self.periodTitles[period] ?? period.rawValue, action: #selector(selectUsagePeriod(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = period.rawValue
            usageMenu.addItem(option)
        }
        usageMenu.addItem(.separator())
        for day in 1...31 {
            let option = NSMenuItem(title: "\(day).", action: #selector(selectResetDay(_:)), keyEquivalent: "")
            option.target = self
            option.tag = day
            resetDayMenu.addItem(option)
        }
        resetDayItem.submenu = resetDayMenu
        usageMenu.addItem(resetDayItem)
        let usageMenuItem = NSMenuItem(title: "Datenverbrauch", action: nil, keyEquivalent: "")
        usageMenuItem.submenu = usageMenu
        options.addItem(usageMenuItem)
        options.addItem(.separator())

        launchItem.target = self
        options.addItem(launchItem)
        let optionsItem = NSMenuItem(title: "Optionen", action: nil, keyEquivalent: "")
        optionsItem.submenu = options
        menu.addItem(optionsItem)
        updateVisibilityItems()
        updateLaunchItem()
        menu.addItem(.separator())
        let support = NSMenuItem(title: "HotspotStatus unterstützen …", action: #selector(openKofi), keyEquivalent: "")
        support.target = self
        support.toolTip = "Öffnet ko-fi.com/timo2488 im Browser."
        menu.addItem(support)
        let about = NSMenuItem(title: "Über HotspotStatus …", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Beenden", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.delegate = self
        item.menu = menu
        updateUsageItems()

        monitor.onReadings = { [weak self] batch in
            DispatchQueue.main.async {
                guard let self = self, !batch.isEmpty else { return }
                for reading in batch { self.readings[reading.name] = reading }
                self.lastBatch = batch.map(\.name)
                self.usage.checkpoint()
                self.updateWiFiPolling()
                self.render()
            }
        }
        if !monitor.start() {
            apiAvailable = false
            detail.title = "Private Hotspot-API nicht verfügbar"
        }
        checkNow()
        tailscale.onChange = { [weak self] in
            self?.updateTailscaleMenu()
            self?.render()
        }
        let defaults = UserDefaults.standard
        tailscale.onRestoreChange = { restore in
            defaults.set(restore.enabled, forKey: "tailscaleRestore")
            defaults.set(restore.wanted, forKey: "tailscaleWanted")
            defaults.set(restore.session, forKey: "tailscaleBootSession")
        }
        tailscale.restore = TailscaleRestore(enabled: defaults.object(forKey: "tailscaleRestore") as? Bool ?? true,
                                             wanted: defaults.bool(forKey: "tailscaleWanted"),
                                             session: defaults.string(forKey: "tailscaleBootSession"),
                                             current: TailscaleRestore.bootSession)
        updateTailscaleMenu()
        tailscale.start()
        tailscale.polls = tailscaleBar != .off
        // Verbindungswechsel und Hotspot-Daten sind ereignisbasiert.
        // WLAN-RSSI wird bei normalem WLAN in größeren Abständen geprüft.
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.wifiConnected = path.status == .satisfied
                self.pathExpensive = path.isExpensive
                self.wifiRSSI = nil
                self.updateWiFiPolling()
                self.checkNow()
            }
        }
        pathMonitor.start(queue: pathQueue)
        // WLAN ein- oder ausschalten ändert ohne Verbindung keinen Netzwerkweg.
        CWWiFiClient.shared().delegate = self
        try? CWWiFiClient.shared().startMonitoringEvent(with: .powerDidChange)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didSleep),
            name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        tailscale.refresh()
        usage.checkpoint()
        updateUsageItems()
    }

    @objc private func toggleTechnology() {
        guard !showTechnology || showSignal || showBattery else { return }
        showTechnology.toggle()
        UserDefaults.standard.set(showTechnology, forKey: "showTechnology")
        updateVisibilityItems()
        render()
    }

    @objc private func toggleSignal() {
        guard !showSignal || showTechnology || showBattery else { return }
        showSignal.toggle()
        UserDefaults.standard.set(showSignal, forKey: "showSignal")
        updateVisibilityItems()
        render()
    }

    @objc private func toggleBattery() {
        guard !showBattery || showTechnology || showSignal else { return }
        showBattery.toggle()
        UserDefaults.standard.set(showBattery, forKey: "showBattery")
        updateVisibilityItems()
        render()
    }

    @objc private func toggleWiFiIcon() {
        showWiFiIcon.toggle()
        UserDefaults.standard.set(showWiFiIcon, forKey: "showWiFiIcon")
        updateVisibilityItems()
        render()
    }

    @objc private func toggleWiFiMonitor() {
        monitorWiFi.toggle()
        UserDefaults.standard.set(monitorWiFi, forKey: "monitorWiFi")
        updateVisibilityItems()
        updateWiFiPolling()
        render()
    }

    @objc private func toggleUsage() {
        showUsage.toggle()
        UserDefaults.standard.set(showUsage, forKey: "showUsage")
        updateVisibilityItems()
        updateUsageItems()
    }

    @objc private func selectUsagePeriod(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let period = DataUsage.Period(rawValue: raw) else { return }
        usagePeriod = period
        UserDefaults.standard.set(raw, forKey: "usagePeriod")
        updateVisibilityItems()
        updateUsageItems()
    }

    @objc private func selectResetDay(_ sender: NSMenuItem) {
        usageResetDay = sender.tag
        UserDefaults.standard.set(sender.tag, forKey: "usageResetDay")
        updateVisibilityItems()
        updateUsageItems()
    }

    // Gezählt wird bei iPhone-Hotspot und bei Netzen, die macOS als teuer markiert.
    private func updateUsageTracking() {
        let metered = wifiConnected && (connectedName != nil || pathExpensive)
        usage.update(meteredInterface: metered ? wifiInterface : nil)
        updateUsageItems()
    }

    private func updateUsageItems() {
        let format = { (bytes: UInt64) in Self.byteFormatter.string(fromByteCount: Int64(clamping: bytes)) }
        usageItem.title = "Diese Sitzung: \(format(usage.session))"
        let start = DataUsage.periodStart(usagePeriod, resetDay: usageResetDay)
        let total = usage.total(since: start)
        switch usagePeriod {
        case .day: usageTotalsItem.title = "Heute: \(format(total))"
        case .week: usageTotalsItem.title = "Diese Woche: \(format(total))"
        case .month: usageTotalsItem.title = "Seit \(Self.shortDateFormatter.string(from: start)): \(format(total))"
        }
        usageItem.isHidden = !showUsage || !usage.isActive
        usageTotalsItem.isHidden = !showUsage || !(usage.isActive || total > 0)
    }

    // CoreWLAN liefert RSSI in dBm. Diese Grenzen sind bewusst nur eine
    // grobe Qualitätsanzeige, kein Geschwindigkeits- oder Internettest.
    private func wiFiBars(_ rssi: Int) -> Int {
        if rssi >= -55 { return 4 }
        if rssi >= -65 { return 3 }
        if rssi >= -75 { return 2 }
        if rssi >= -85 { return 1 }
        return 0
    }

    // Der WLAN-Empfang zählt bei normalem WLAN und bei einem Hotspot, von dem das iPhone
    // (noch) keine Mobilfunkdaten liefert.
    private var usesWiFiSignal: Bool {
        monitorWiFi && wifiConnected && !isSleeping && (connectedName == nil || currentReading() == nil)
    }

    private func updateWiFiPolling() {
        wifiTimer?.invalidate()
        wifiTimer = nil
        guard usesWiFiSignal else { return }
        refreshWiFiSignal()
        wifiTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.refreshWiFiSignal()
        }
    }

    private func refreshWiFiSignal() {
        guard usesWiFiSignal else { return }
        // CoreWLAN kann bei fehlenden Berechtigungen oder manchen Adaptern
        // keinen sinnvollen RSSI liefern. In diesem Fall keine Balken erfinden.
        let interface = CWWiFiClient.shared().interface()
        let rssi = interface?.rssiValue() ?? 0
        let newRSSI: Int? = rssi < 0 ? rssi : nil
        let previousBars = wifiRSSI.map(wiFiBars)
        let nextBars = newRSSI.map(wiFiBars)
        let hadRSSI = wifiRSSI != nil
        wifiRSSI = newRSSI
        // Die Menüleiste wird nur bei einer anderen Signalstufe neu aufgebaut.
        if previousBars != nextBars || hadRSSI != (newRSSI != nil) { render() }
    }

    @objc private func toggleAnimateBars() {
        animateBars.toggle()
        UserDefaults.standard.set(animateBars, forKey: "animateBars")
        updateVisibilityItems()
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        DispatchQueue.main.async { [weak self] in self?.render() }
    }

    @objc private func toggleScanSearch() {
        scanSearch.toggle()
        UserDefaults.standard.set(scanSearch, forKey: "scanSearch")
        updateVisibilityItems()
        render()
    }

    private func updateScan() {
        statusView.bars.scanInterval = isSleeping || scanInterval <= 0 ? nil : TimeInterval(scanInterval)
    }

    @objc private func selectScanInterval(_ sender: NSMenuItem) {
        scanInterval = sender.tag
        UserDefaults.standard.set(scanInterval, forKey: "scanInterval")
        updateVisibilityItems()
        updateScan()
        // Gleich einmal zeigen, damit die Wahl sichtbar ist.
        if scanInterval > 0 { statusView.bars.scan() }
    }

    @objc private func toggleSignalColor() {
        colorSignal.toggle()
        UserDefaults.standard.set(colorSignal, forKey: "colorSignal")
        updateVisibilityItems()
        render()
    }

    private static let kofi = URL(string: "https://ko-fi.com/timo2488")!

    @objc private func openKofi() { NSWorkspace.shared.open(Self.kofi) }

    @objc private func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                    .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centered]
        let credits = NSMutableAttributedString(
            string: "Hotspot, WLAN und Tailscale auf einen Blick in der Menüleiste. Alles läuft nur auf diesem Mac.\nMIT-Lizenz · kostenlos\n",
            attributes: style)
        credits.append(NSAttributedString(string: "Auf Ko-fi unterstützen", attributes: style.merging([.link: Self.kofi]) { $1 }))
        // Version und Kanal kommen über build.sh aus version.conf, Copyright aus der Info.plist.
        let info = Bundle.main.infoDictionary ?? [:]
        let version = [info["CFBundleShortVersionString"], info["HSReleaseChannel"]].compactMap { $0 as? String }
            .filter { !$0.isEmpty }.joined(separator: " ")
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationVersion: version])
    }

    private func updateLaunchItem() {
        launchItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Autostart konnte nicht geändert werden"
            alert.informativeText = "\(error.localizedDescription)\nPrüfe die Anmeldeobjekte in den macOS-Systemeinstellungen."
            alert.runModal()
        }
        updateLaunchItem()
    }

    @objc private func didSleep() {
        isSleeping = true
        tailscale.polls = false
        render()
        usage.checkpoint()
        wifiTimer?.invalidate()
        wifiTimer = nil
    }

    @objc private func didWake() {
        isSleeping = false
        tailscale.refresh()
        tailscale.polls = tailscaleBar != .off
        updateScan()
        updateWiFiPolling()
        checkNow()
    }

    @objc private func quit() {
        usage.checkpoint()
        wifiTimer?.invalidate()
        pathMonitor.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        monitor.stop()
        tailscale.stop()
        NSApp.terminate(nil)
    }

    @objc private func checkNow() {
        monitor.refresh()
        // Ein Wechsel während einer laufenden Prüfung wird nicht verworfen, sondern danach erneut geprüft.
        guard !checking else { recheck = true; return }
        checking = true
        let interface = CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
        let expensive = pathExpensive
        DispatchQueue.global(qos: .utility).async {
            let name = hotspotName(interface: interface, expensive: expensive)
            DispatchQueue.main.async {
                self.checking = false
                self.wifiInterface = interface
                self.connectedName = name
                if self.currentReading() != nil { self.wifiRSSI = nil }
                self.updateWiFiPolling()
                self.updateUsageTracking()
                self.render()
                if self.recheck {
                    self.recheck = false
                    self.checkNow()
                }
            }
        }
    }

    // MARK: Tailscale

    // Symbol für die Menüleiste als Ampel, gefüllt bei aktivem Exit-Node.
    private func tailscaleBarSymbol() -> (look: TailscaleIconView.Look?, spoken: String?) {
        guard tailscale.isInstalled, tailscale.hasAnswered else { return (nil, nil) }
        let status = tailscale.status
        let connected = status?.connected ?? false, exit = status?.exitNode
        switch tailscaleBar {
        case .off: return (nil, nil)
        case .connected where !connected: return (nil, nil)
        case .exitNode where !connected || exit == nil: return (nil, nil)
        default: break
        }
        return (.init(level: status?.level ?? .bad, exitNode: connected && exit != nil), tailscaleTitle(status))
    }

    private func tailscaleTitle(_ status: TailscaleStatus?) -> String {
        guard let status = status else {
            return tailscale.hasAnswered ? "Tailscale: nicht erreichbar" : "Tailscale: wird abgefragt …"
        }
        switch status.state {
        case .running:
            let title = status.exitNode.map { "Tailscale: verbunden über \($0.name)" } ?? "Tailscale: verbunden"
            return status.warnings.isEmpty ? title : title + " (Warnung)"
        case .stopped: return "Tailscale: getrennt"
        case .needsLogin: return "Tailscale: Anmeldung erforderlich"
        case .starting: return "Tailscale: verbindet …"
        case .unknown: return "Tailscale: Status unbekannt"
        }
    }

    private func menuItem(_ title: String, _ action: Selector?, _ object: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        item.representedObject = object
        return item
    }

    // Titel mit rechtsbündigem Zusatz, z. B. Gerätename links, IP rechts.
    private func twoColumnTitle(_ left: String, _ right: String?, dimmed: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 280)]
        let font = NSFont.menuFont(ofSize: 0)
        let text = NSMutableAttributedString(string: left, attributes: [
            .font: font, .paragraphStyle: style,
            .foregroundColor: dimmed ? NSColor.secondaryLabelColor : NSColor.labelColor])
        if let right = right {
            text.append(NSAttributedString(string: "\t" + right, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular),
                .paragraphStyle: style, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        return text
    }

    private func updateTailscaleMenu() {
        tailscaleItem.isHidden = !tailscale.isInstalled
        guard tailscale.isInstalled else { return }
        let status = tailscale.status
        tailscaleItem.title = tailscaleTitle(status)
        tailscaleMenu.removeAllItems()

        if let status = status {
            // Warum das Symbol orange ist.
            for warning in status.warnings.prefix(4) {
                let line = warning.replacingOccurrences(of: "\n", with: " ")
                let item = menuItem("⚠︎ " + (line.count > 80 ? line.prefix(79) + "…" : line), nil)
                item.toolTip = warning
                tailscaleMenu.addItem(item)
            }
            if !status.warnings.isEmpty { tailscaleMenu.addItem(.separator()) }
            if let tailnet = status.tailnet {
                tailscaleMenu.addItem(menuItem("Tailnet: \(tailnet)", nil))
            }
            if let ip = status.selfIP {
                let copy = menuItem("", #selector(copyTailscaleValue(_:)), ip)
                copy.attributedTitle = twoColumnTitle("Diese IP kopieren", ip, dimmed: false)
                tailscaleMenu.addItem(copy)
            }
            switch status.state {
            case .running, .starting:
                tailscaleMenu.addItem(menuItem("Trennen", #selector(tailscaleDisconnect)))
            case .stopped:
                tailscaleMenu.addItem(menuItem("Verbinden", #selector(tailscaleConnect)))
                if let error = tailscale.restoreError {
                    let line = menuItem("⚠︎ Automatisches Verbinden fehlgeschlagen", nil)
                    line.toolTip = error
                    tailscaleMenu.addItem(line)
                }
            case .needsLogin, .unknown:
                tailscaleMenu.addItem(menuItem("In Tailscale anmelden …", #selector(openTailscale)))
            }
            tailscaleMenu.addItem(.separator())

            // Geräte: Klick kopiert die IP, mit ⌥ den MagicDNS-Namen.
            let devices = NSMenu()
            var wasOnline = true
            for peer in status.peers {
                if wasOnline && !peer.online && devices.numberOfItems > 0 { devices.addItem(.separator()) }
                wasOnline = peer.online
                let copyIP = menuItem("", #selector(copyTailscaleValue(_:)), peer.ip)
                copyIP.attributedTitle = twoColumnTitle(peer.name, peer.ip, dimmed: !peer.online)
                copyIP.isEnabled = peer.ip != nil
                devices.addItem(copyIP)
                let copyName = menuItem("", #selector(copyTailscaleValue(_:)), peer.dnsName)
                copyName.attributedTitle = twoColumnTitle(peer.name, peer.dnsName, dimmed: !peer.online)
                copyName.isAlternate = true
                copyName.keyEquivalentModifierMask = .option
                copyName.isEnabled = peer.dnsName != nil
                devices.addItem(copyName)
            }
            if devices.numberOfItems == 0 { devices.addItem(menuItem("Keine Geräte", nil)) }
            devices.addItem(.separator())
            devices.addItem(menuItem("Klick kopiert die IP, mit ⌥ den Namen", nil))
            let online = status.peers.filter(\.online).count
            let devicesItem = menuItem("Geräte (\(online) online)", nil)
            devicesItem.submenu = devices
            tailscaleMenu.addItem(devicesItem)

            // Exit-Node
            let exitMenu = NSMenu()
            let none = menuItem("Keiner", #selector(selectExitNode(_:)))
            none.state = status.exitNode == nil ? .on : .off
            exitMenu.addItem(none)
            let candidates = status.peers.filter(\.exitNodeOption)
            if !candidates.isEmpty { exitMenu.addItem(.separator()) }
            for peer in candidates {
                let option = menuItem(peer.online ? peer.name : "\(peer.name) (offline)", #selector(selectExitNode(_:)), peer.ip)
                option.state = peer.isExitNode ? .on : .off
                option.isEnabled = peer.online && peer.ip != nil
                exitMenu.addItem(option)
            }
            let exitItem = menuItem(status.exitNode.map { "Exit-Node: \($0.name)" } ?? "Exit-Node: keiner", nil)
            exitItem.submenu = exitMenu
            exitItem.isEnabled = status.connected
            tailscaleMenu.addItem(exitItem)
            tailscaleMenu.addItem(.separator())
        } else {
            // Abfrage fehlgeschlagen: Meldung zeigen und neuen Versuch anbieten.
            if let error = tailscale.lastError {
                for line in error.split(separator: "\n").prefix(4) {
                    tailscaleMenu.addItem(menuItem(String(line.prefix(80)), nil))
                }
            }
            tailscaleMenu.addItem(menuItem("Erneut prüfen", #selector(refreshTailscale)))
            tailscaleMenu.addItem(.separator())
        }

        // Anzeige in der Menüleiste
        let barMenu = NSMenu()
        for (mode, title) in [(TailscaleBar.always, "Immer"), (.connected, "Nur wenn verbunden"),
                              (.exitNode, "Nur mit Exit-Node"), (.off, "Aus")] {
            let option = menuItem(title, #selector(selectTailscaleBar(_:)), mode.rawValue)
            option.state = mode == tailscaleBar ? .on : .off
            barMenu.addItem(option)
        }
        barMenu.addItem(.separator())
        barMenu.addItem(menuItem("Animation", nil))
        for (motion, title) in [(TailscaleIconView.Motion.continuous, "Läuft, solange alles in Ordnung ist"),
                                (.onChange, "Nur beim Verbinden und Wechseln"), (.off, "Keine")] {
            let option = menuItem(title, #selector(selectTailscaleMotion(_:)), motion.rawValue)
            option.state = motion == tailscaleMotion ? .on : .off
            option.indentationLevel = 1
            barMenu.addItem(option)
        }
        let barItem = menuItem("In der Menüleiste", nil)
        barItem.submenu = barMenu
        tailscaleMenu.addItem(barItem)
        let restoreItem = menuItem("Nach Neustart wieder verbinden", #selector(toggleTailscaleRestore))
        restoreItem.state = tailscale.restore?.enabled == true ? .on : .off
        restoreItem.toolTip = "Verbindet Tailscale nach einem Neustart des Macs, wenn es davor verbunden war."
        tailscaleMenu.addItem(restoreItem)
        tailscaleMenu.addItem(menuItem("Tailscale öffnen", #selector(openTailscale)))
    }

    @objc private func copyTailscaleValue(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func tailscaleCommandFinished(_ error: String?) {
        guard let error = error else { return }
        let alert = NSAlert()
        alert.messageText = "Tailscale-Befehl fehlgeschlagen"
        alert.informativeText = error
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func tailscaleConnect() { tailscale.connect { [weak self] in self?.tailscaleCommandFinished($0) } }
    @objc private func tailscaleDisconnect() { tailscale.disconnect { [weak self] in self?.tailscaleCommandFinished($0) } }

    @objc private func selectExitNode(_ sender: NSMenuItem) {
        tailscale.setExitNode(sender.representedObject as? String) { [weak self] in self?.tailscaleCommandFinished($0) }
    }

    @objc private func selectTailscaleBar(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = TailscaleBar(rawValue: raw) else { return }
        tailscaleBar = mode
        tailscale.polls = mode != .off
        UserDefaults.standard.set(raw, forKey: "tailscaleBar")
        updateTailscaleMenu()
        render()
    }

    @objc private func selectTailscaleMotion(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let motion = TailscaleIconView.Motion(rawValue: raw) else { return }
        tailscaleMotion = motion
        UserDefaults.standard.set(raw, forKey: "tailscaleMotion")
        updateTailscaleMenu()
        render()
    }

    @objc private func toggleTailscaleRestore() {
        tailscale.restore?.enabled.toggle()
        updateTailscaleMenu()
    }

    @objc private func refreshTailscale() { tailscale.refresh() }

    @objc private func openTailscale() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
    }

    // Sucht die Gerätedaten zum per DHCP erkannten Hotspot.
    private func currentReading() -> Reading? {
        guard let name = connectedName else { return nil }
        if let exact = readings[name] { return exact }
        let key = normalizedDeviceName(name)
        if !key.isEmpty, let match = readings.values.first(where: { normalizedDeviceName($0.name) == key }) {
            return match
        }
        // Meldet die API gerade genau ein Gerät, ist es so gut wie sicher der verbundene Hotspot.
        if lastBatch.count == 1 { return readings[lastBatch[0]] }
        return nil
    }

    // WLAN-Symbol und Empfang zum Router bzw. zum iPhone.
    private func showWiFiStatus(kind: String, title: String) {
        let bars = wifiRSSI.map(wiFiBars)
        let shownBars = showSignal ? bars : nil
        let spoken = title + (bars.map { ", WLAN-Signal \($0) von 4" } ?? "")
        if !showWiFiIcon && shownBars == nil {
            setStatus(kind: kind, text: "ᶻz", spoken: spoken)
        } else {
            setStatus(kind: kind, wifi: showWiFiIcon, text: nil, bars: shownBars, spoken: spoken)
        }
        detail.title = title + (wifiRSSI.map { " | RSSI: \($0) dBm" } ?? " | Signalstärke nicht verfügbar")
    }

    private func render() {
        guard let name = connectedName else {
            if monitorWiFi && wifiConnected {
                showWiFiStatus(kind: "wifi", title: "WLAN verbunden")
                return
            }
            // Ist WLAN ausgeschaltet, sucht der Mac nicht.
            let looking = !wifiConnected && (CWWiFiClient.shared().interface()?.powerOn() ?? false)
            setStatus(kind: "idle", text: "ᶻz", searching: looking, spoken: "HotspotStatus, keine Verbindung")
            if apiAvailable { detail.title = "Kein aktiver Hotspot erkannt" }
            return
        }
        guard let reading = currentReading() else {
            // Verbunden, aber das iPhone meldet keine Mobilfunkdaten: Das ist keine Suche mehr.
            if monitorWiFi && wifiConnected {
                showWiFiStatus(kind: "hotspot:" + name, title: "\(name) – keine Mobilfunkdaten vom iPhone")
            } else {
                setStatus(kind: "hotspot:" + name, text: "ᶻz", spoken: "\(name), keine Mobilfunkdaten")
                detail.title = "\(name) – keine Mobilfunkdaten vom iPhone"
            }
            return
        }
        let bars = max(0, min(4, reading.bars))
        let battery = max(0, min(100, reading.battery))
        var spoken = [reading.technology, "Signal \(bars) von 4", "Akku \(battery) Prozent"]
        if reading.charging { spoken.append("lädt") }
        setStatus(kind: "hotspot:" + name, text: showTechnology ? reading.technology : nil,
                  bars: showSignal ? bars : nil, battery: battery, charging: reading.charging,
                  spoken: spoken.joined(separator: ", "))
        detail.title = name
    }
}

@main
enum HotspotStatusApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = Controller()
        app.delegate = controller
        // delegate ist schwach: Der Controller muss bis zum Ende von run() leben.
        withExtendedLifetime(controller) { app.run() }
    }
}
