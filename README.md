# HotspotStatus 4.1 Beta 14

Menüleisten-App für iPhone-Hotspot, normales WLAN und Tailscale auf macOS 13+.

<img src="Bilder/Vorschau.png" width="830" alt="HotspotStatus in der Menüleiste, hell und dunkel: iPhone-Hotspot, schwacher Empfang, WLAN, Verbindungssuche, Exit-Node aktiv, Tailscale getrennt">

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Unterst%C3%BCtze%20das%20Projekt-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/hoerspielbox)

<img src="Bilder/Animation.gif" width="320" alt="Animation: rotes Suchlicht, Übergang zum Empfang, Exit-Node-Pfeil">

## Funktionen

* iPhone-Hotspot: Mobilfunktyp, Signalbalken und Akkusymbol (jeweils konfigurierbar).
* Normales WLAN: optionales WLAN-Symbol und RSSI-basierte Signalbalken.
* Farbige Signalbalken, Schlafsymbol ohne Verbindung, Autostart und natives Infofenster.
* Animierte Signalbalken: Ändert sich die Signalstärke, füllt oder leert sich nur der betroffene Balken, die Farbe blendet weich über (abschaltbar, ruht bei „Bewegung reduzieren“).
* Datenverbrauch im Menü: aktuelle Sitzung und wahlweise pro Tag, pro Woche (ab Montag) oder pro Monat mit einstellbarem Starttag (1.–31.; fällt der Tag weg, z. B. der 31. im Februar, gilt der letzte Tag des Monats). Gezählt wird bei iPhone-Hotspot und bei Netzen, die macOS als teuer markiert.
* Rotes Lauflicht über den Signalbalken, solange nach einer Verbindung gesucht wird; auf Wunsch auch zwischendurch (alle 15 s, 30 s oder jede Minute; Optionen → Rotes Lauflicht)
* Tailscale (optional, wenn installiert): Status, eigene IP, Verbinden/Trennen, Geräteliste (Klick kopiert die IP, mit ⌥ den MagicDNS-Namen), Exit-Node-Auswahl und ein Ampel-Symbol in der Menüleiste: Grün mit umlaufendem Lichtstreifen = alles in Ordnung, Orange = Warnung oder Verbindungsaufbau (Grund steht im Menü), Rot ohne Linien = getrennt, abgemeldet oder nicht erreichbar. Ein blauer Pfeil zeigt einen aktiven Exit-Node an. Anzeige und Animation sind unter Tailscale → In der Menüleiste einstellbar. Damit kann das Tailscale-Symbol ausgeblendet werden: Systemeinstellungen → Menüleiste → Tailscale ausschalten. Die Tailscale-App muss weiterlaufen. „Nach Neustart wieder verbinden“ (Standard: an) schaltet Tailscale nach einem Neustart des Macs wieder ein, sobald Netz da ist, wenn es davor verbunden war.
* Einstellungen bleiben beim Update erhalten.

## Bilder

Alle Namen, Adressen und Werte in den Bildern sind erfunden.

**Tailscale:** Geräte, Exit-Node und Status

<img src="Bilder/Tailscale.png" width="830" alt="Menü mit Datenverbrauch, Tailscale-Untermenü und Geräteliste">

**Optionen:** Anzeige, Lauflicht und Datenverbrauch

<img src="Bilder/Optionen.png" width="700" alt="Menü mit den Untermenüs Optionen und Datenverbrauch">

## Installation

1. Lade **HotspotStatus-4.1-Beta-14.zip** unter [Releases](../../releases) herunter und entpacke es.
2. Zieh **HotspotStatus.app** in den Ordner **Programme**.
3. Starte HotspotStatus per Doppelklick. macOS meldet beim ersten Mal, dass es die App nicht überprüfen kann. Das liegt daran, dass HotspotStatus nicht über Apples kostenpflichtiges Entwicklerprogramm beglaubigt ist. So öffnest du die App trotzdem:
   - Klick in der Meldung auf **Fertig** (nicht „In den Papierkorb legen“).
   - Öffne **Systemeinstellungen → Datenschutz & Sicherheit** und scrolle nach unten.
   - Bei „HotspotStatus wurde blockiert …“ klickst du auf **Dennoch öffnen** und bestätigst mit deinem Passwort oder Touch ID.

   Wer lieber sicher gehen will, schaut sich den Code an und baut die App selbst (siehe [Bauen](#bauen)).
4. HotspotStatus erscheint oben in der Menüleiste. Für den Autostart: **Optionen → Bei Anmeldung starten**.

Voraussetzung: macOS 13 (Ventura) oder neuer. Die App ist für Apple Silicon und Intel gebaut, benutzt und getestet wird sie auf Apple Silicon mit macOS 27. Tailscale ist optional.

## Bauen

Du brauchst die Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

Das baut `HotspotStatus.app` für den eigenen Mac, signiert sie lokal („ad hoc“) und startet sie. Für den Autostart die App nach `/Applications` legen und von dort starten.

`./release.sh` baut für Apple Silicon und Intel, packt die App als `dist/HotspotStatus-<Version>.zip` und gibt die SHA-256-Prüfsumme aus. Mit eigenem Zertifikat signieren: `HOTSPOTSTATUS_SIGN_IDENTITY="Name des Zertifikats"` voranstellen.

Version und Buildnummer werden zentral in `version.conf` gepflegt. Die Bundle-ID bleibt für bestehende Einstellungen und den Autostart unverändert.

## Technische Hinweise

Verbindungswechsel werden ereignisbasiert erkannt. Bei normalem WLAN wird RSSI höchstens alle 15 Sekunden geprüft. Der Timer wird beim Ruhezustand angehalten und läuft bei einem iPhone-Hotspot nur, solange das iPhone keine Mobilfunkdaten liefert; dann zeigen WLAN-Symbol und Balken den Empfang zum iPhone. Die Menüleistenanzeige wird bei RSSI-Änderungen nur aktualisiert, wenn sich die Signalstufe ändert. RSSI ist keine Geschwindigkeitsmessung.

Der Datenverbrauch nutzt die 64-Bit-Zähler der WLAN-Schnittstelle (dieselbe Quelle wie `netstat`), wird nur bei Ereignissen aktualisiert (Menü öffnen, Verbindungswechsel, Hotspot-Meldung, Ruhezustand, Beenden) und pro Tag für 70 Tage gespeichert. Gezählt wird der gesamte Verkehr des Macs über diese Verbindung; der Wert kann vom Zähler des Mobilfunkanbieters abweichen.

Tailscale wird über dessen Kommandozeile gesteuert (`/Applications/Tailscale.app/Contents/MacOS/Tailscale`, alternativ Homebrew). Abgefragt wird ohne Dauerprozess: beim Öffnen des Menüs, nach eigenen Befehlen, beim Aufwachen, wenn macOS eine Änderung der Netzwerkwege meldet und alle 30 s, sofern das Symbol nicht auf „Aus“ steht (eine Abfrage dauert ca. 30 ms).

Die Hotspot-Funktion nutzt **private Apple-Schnittstellen** und eine DHCP-Heuristik (WLAN-Schnittstelle, `172.20.10.1` oder als teuer markiertes Netz mit Gerätename). Das ist nicht für den Mac App Store geeignet und kann nach macOS-Updates ausfallen. Der Ladestatus des iPhones wird möglicherweise nicht korrekt gemeldet.

## Langzeittest (4.0 RC1)

Messung vom 25.11.2026 auf einem MacBook mit M5 Pro: 6 Tage, 17 Stunden und 17 Minuten Prozesslaufzeit, 136,90 Sekunden CPU-Zeit, 44,88 MiB RSS und ca. 50 MB physischer Speicher. Energiebedarf in der Aktivitätsanzeige: 0,0 bis kurzzeitig 1,1. Die CPU-Zeit entspricht ca. 0,0236 % eines CPU-Kerns über die gesamte Laufzeit einschließlich möglicher Ruhezeiten. Einzelmessung, keine garantierten Leistungswerte.

Die App wird lokal ad hoc signiert, nicht von Apple notarisiert.

## ☕ Unterstütze das Projekt

HotspotStatus ist kostenlos und bleibt es. Wenn du mir einen Kaffee spendieren magst: ☕️

[![Ko-fi](https://img.shields.io/badge/Ko--fi-Unterst%C3%BCtze%20das%20Projekt-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/timo2488)

## Lizenz

[MIT](LICENSE). © 2026 Timo Heinsohn. Du darfst HotspotStatus frei benutzen, verändern und weitergeben, solange der Copyright-Hinweis erhalten bleibt.
