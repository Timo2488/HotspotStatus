# Changelog

## 4.1 Beta 14

* Neu: „HotspotStatus unterstützen …“ im Menü und ein Link im Info-Fenster öffnen die Ko-fi-Seite im Browser. Die App selbst baut dafür keine Verbindung auf.

## 4.1 Beta 13

* „Über HotspotStatus“ zeigt eine Kurzbeschreibung und neben der Version auch die Beta-Nummer.
* HotspotStatus steht jetzt unter der MIT-Lizenz (Datei `LICENSE`).
* `release.sh` baut die App für Apple Silicon und Intel und packt sie als ZIP.

## 4.1 Beta 12

* Neu: Tailscale → „Nach Neustart wieder verbinden“ (Standard: an). Tailscale kann beim Hochfahren direkt nach dem Verbinden wieder abgeschaltet werden, sehr wahrscheinlich von der Tailscale-App selbst. War Tailscale vor dem Neustart verbunden, schaltet HotspotStatus es wieder ein, sobald Netz da ist (höchstens drei Versuche). Wurde es vorher getrennt, bleibt es aus.

## 4.1 Beta 11

* Der blaue Exit-Node-Pfeil ist animiert: Kommt der Lichtstreifen am unteren Knoten an, schießt der Pfeil hinaus und ein neuer rückt nach, als ginge ein Datenpaket nach draußen. Er folgt der Einstellung der Tailscale-Animation und steht bei Orange still.

## 4.1 Beta 10

* Neu: Ist ein Exit-Node aktiv, steht unten rechts am Tailscale-Dreieck ein blauer Pfeil. Ist der Exit-Node offline, wird das Dreieck zusätzlich orange.

## 4.1 Beta 9

* Behoben: Das rote Suchlicht lief endlos, wenn ein Hotspot verbunden war, das iPhone aber keine Mobilfunkdaten lieferte. Die App zeigt dann WLAN-Symbol und Empfang zum iPhone, im Menü steht „keine Mobilfunkdaten vom iPhone“. Kommen die Daten, wechselt die Anzeige.
* Behoben: Eine Empfangsänderung kurz nach dem Verbinden brach den Übergang ab. Er läuft jetzt immer zu Ende, danach gilt der neueste Wert.

## 4.1 Beta 8

* Weicher Übergang von der Suche zum Empfang: Das rote Licht läuft langsam von links bis zur Empfangsstärke, bleibt dort stehen und wechselt Balken für Balken in die zugehörige Farbe (zu Grün über Orange und Gelb). Dauert je nach Empfang etwa 2 bis 3 Sekunden.

## 4.1 Beta 7

* Neu: Solange keine Verbindung besteht oder die Daten des Hotspots noch fehlen, läuft ein rotes Licht mit Nachleuchten über leere Balken hin und her, statt „ᶻz“ zu zeigen. Steht die Verbindung, füllen sich die Balken sichtbar.
* „ᶻz“ bleibt, wenn der Mac nicht sucht (WLAN ausgeschaltet), bei „Bewegung reduzieren“, bei ausgeblendeten Balken oder wenn die Option aus ist.
* Optionen → Rotes Lauflicht: „Bei der Verbindungssuche“ (Standard: an), zusätzlich alle 15 Sekunden, alle 30 Sekunden oder jede Minute (Standard: „Sonst nie“). Ändert sich dabei der Empfang, hat der Balkenwechsel Vorrang.
* Balkenwechsel sind auffälliger: langsamer, jeder neue Balken federt kräftig nach, wegfallende zucken zusammen.

## 4.1 Beta 6

* Das Tailscale-Symbol ist jetzt eine Ampel. Grün: verbunden, keine Warnungen. Orange: Tailscale meldet eine Warnung, der Mac oder der Exit-Node ist offline, oder die Verbindung wird aufgebaut. Rot: getrennt, abgemeldet oder nicht erreichbar.
* Bei Problemen bleibt das Symbol sichtbar, statt zu verschwinden (neuer Standard „Immer“; „Nur wenn verbunden“ gibt es weiter).
* Die Animation ist deutlich sichtbar: Ein breiter Lichtstreifen läuft von Knoten zu Knoten, jeder Knoten leuchtet bei der Ankunft auf. Sie läuft nur bei Grün. Bei Rot fehlen die Verbindungslinien, der Zustand ist also auch ohne Farbe erkennbar.
* Warnungen stehen oben im Tailscale-Untermenü.
* Der Status wird zusätzlich alle 30 s abgefragt, damit Grün nicht veraltet ist. Das Menü wird nur bei echten Änderungen neu aufgebaut.

## 4.1 Beta 5

* Neu: Über das Tailscale-Symbol in der Menüleiste läuft ein Lichtpunkt wie ein Komet im Kreis über die Verbindungslinien. Einstellbar unter Tailscale → In der Menüleiste → Animation: „Lichtpunkt läuft dauerhaft“ (Standard), „Nur beim Verbinden und Wechseln“ (zwei Runden, z. B. beim Start oder Exit-Node-Wechsel) oder „Keine“.
* Gezeichnet wird weiter das unveränderte SF-Symbol; eine Maske dunkelt nur die Punkte der Linien ab. In Ruhe ist es pixelgleich mit dem bisherigen Symbol (geprüft). Die Lage der Punkte wird aus dem gezeichneten Symbol gemessen.
* Die Animation läuft im Render-Server von macOS (Core Animation, höchstens 30 Bilder/s) und pausiert bei „Bewegung reduzieren“ und im Ruhezustand.

## 4.1 Beta 4

* Behoben: „Tailscale: nicht erreichbar“, sobald HotspotStatus über Finder, Dock oder die Anmeldung gestartet wurde statt aus dem Terminal. Die Tailscale-Datei ist App und Kommandozeile zugleich und entscheidet anhand der Umgebung (etwa `TERM`, `SHLVL`), als was sie läuft. Ohne Terminal-Variablen versuchte sie, eine zweite Tailscale-App zu starten, meldete „Another instance is already running“ und endete trotzdem erfolgreich. HotspotStatus setzt jetzt `TAILSCALE_BE_CLI=1` und erzwingt so die Kommandozeile (nachgestellt mit Start ohne Terminal-Variablen: vorher Fehler, jetzt keiner).
* Robuster: Tailscale-Ausgaben gehen in temporäre Dateien statt in Pipes, gewartet wird nur auf das Ende des Prozesses. Antwortet Tailscale nicht, wird der Aufruf nach 10 s beendet und als Fehler gemeldet, statt weitere Abfragen zu blockieren.
* Schlägt eine Abfrage fehl, zeigt das Tailscale-Untermenü den Grund (Meldung, Größe und Anfang der Antwort) und „Erneut prüfen“.
* Bis zur ersten Antwort steht „Tailscale: wird abgefragt …“ statt „nicht erreichbar“.

## 4.1 Beta 3

* Tailscale-Integration im Menü (nur sichtbar, wenn Tailscale installiert ist): Status mit Tailnet und Exit-Node, eigene IP kopieren, Verbinden/Trennen, Geräteliste (online zuerst; Klick kopiert die IP, mit ⌥ den MagicDNS-Namen), Exit-Node wählen.
* Optionales Tailscale-Symbol in der Menüleiste: „Aus“, „Wenn verbunden“ (Standard) oder „Nur mit Exit-Node“; gefüllt bei aktivem Exit-Node.
* Abfrage über die Tailscale-Kommandozeile ohne Timer und ohne Dauerprozess; ausgelöst durch Menü öffnen, eigene Befehle, Aufwachen und Netzwerkänderungen. Ein dauerhafter Ereignisstrom (`tailscale debug watch-ipn`) wurde gemessen und verworfen (ca. 45 MB zusätzlicher Speicher).
* Fehlgeschlagene Tailscale-Befehle werden mit der Meldung von Tailscale angezeigt.

## 4.1 Beta 2

* Animierte Signalbalken bei WLAN und Mobilfunk: Neue Balken füllen sich nacheinander von unten, der oberste federt kurz nach; wegfallende Balken leeren sich von rechts nach links. Die Farbe (grün/orange/rot) blendet weich über.
* Die Balken sind gezeichnet statt Textzeichen; Größe, Abstand und Rahmen werden zur Laufzeit am gezeichneten ▮ und ▯ der Menüleistenschrift gemessen, damit der Look von 4.0 bleibt.
* Neue Option „Balken animieren“ unter „Optionen“ (Standard: an). Keine Animation bei „Bewegung reduzieren“, beim Verbindungswechsel und beim ersten Anzeigen.
* Animiert wird nur bei einer echten Änderung; wiederholte Meldungen mit gleichen Werten brechen eine laufende Animation nicht ab. Kein Timer, nur Core Animation.
* Programmstart über `@main`, damit der Code auf mehrere Dateien verteilt werden kann (`StatusView.swift`).

## 4.1 Beta 1

Neu aufgesetzt auf 4.0 Stable; Optik und Bedienung der Menüleiste bleiben wie in 4.0.

* Aufgeräumtes Menü: Status, Datenverbrauch, „Verbindung prüfen“, Untermenü „Optionen“, „Über HotspotStatus …“ und „Beenden“. Alle Einstellungen liegen unter „Optionen“.
* Zeile „API-Callback vor … s“ und die WLAN-Hinweiszeile entfernt; beim Warten auf Gerätedaten steht der Hinweis hinter dem Gerätenamen.
* Datenverbrauch: „Diese Sitzung“ und wahlweise „Heute“, „Diese Woche“ oder „Seit <Starttag>“ (Optionen → Datenverbrauch: anzeigen, Pro Tag/Woche/Monat, „Monat beginnt am“ 1.–31.). Gespeichert pro Tag, ohne zusätzlichen Timer.
* Behoben: Bei leerem Gerätenamen im DHCP-Paket wurde die Folgezeile („file =“) als Hotspot-Name gelesen.
* Behoben: Retain-Zyklus zwischen Hotspot-Session und Bridge.
* Behoben: Private Getter werden mit exaktem Rückgabetyp aufgerufen (z. B. liefert `networkType` ein Byte).
* Behoben: WLAN-Balken wurden doppelt eingefärbt.
* Netztyp (LTE, 5G …) über `SFHotspotNetworkTypeString` statt über den Beschreibungstext; Textauswertung bleibt als Rückfall.
* Hotspot-Erkennung nutzt die tatsächliche WLAN-Schnittstelle statt fest `en0`; als teuer markierte Netze mit Gerätename werden auch ohne `172.20.10.1` erkannt.
* Hotspot-Zuordnung toleranter (z. B. „Timos-iPhone“ und „Timo’s iPhone“); meldet die API genau ein Gerät, wird dieses verwendet.
* Verbindungswechsel während einer laufenden Prüfung werden nicht mehr verworfen, sondern direkt danach erneut geprüft.
* VoiceOver-Beschriftung für die Anzeige in der Menüleiste.
* Build-Ziel ausdrücklich macOS 13, wie in der README angegeben.

## 4.0 Stable

* RC1-Kennzeichnung entfernt; Buildnummer 4002.
* Programmlogik unverändert übernommen.
* Langzeittest und bekannte Einschränkungen dokumentiert.

## 4.0 RC1

* Statuszeile des Hotspots auf Gerätename und „API-Callback vor … s“ reduziert.
* Text für nicht erkannten Hotspot verbessert.
* RSSI-Prüfung bei normalem WLAN auf 15 Sekunden angepasst.
* WLAN-Timer pausiert im Ruhezustand; Menüleisten-Update nur bei geänderter RSSI-Signalstufe.
* Versionsangaben in `version.conf` zentralisiert.
* RC1 im Über-Menü gekennzeichnet.

## 3.10 Beta

* Optionale WLAN-Überwachung und WLAN-Symbol ergänzt.

## 3.9

* Schlafsymbol ohne erkannten Hotspot ergänzt.
