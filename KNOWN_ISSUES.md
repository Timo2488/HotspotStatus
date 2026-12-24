# Bekannte Einschränkungen

* iPhone-Ladestatus wird nicht immer zuverlässig erkannt; der Blitz erscheint nur bei gemeldetem Ladevorgang.
* Hotspot-Erkennung verwendet private Apple-API und eine DHCP-Heuristik. Manche Hotspots werden als normales WLAN behandelt.
* CoreWLAN kann abhängig von macOS-Konfiguration keinen RSSI liefern.
* Die Akkuanzeige kann bei angeschlossenem Ladekabel ausfallen (im Alltag beobachtet).
* Private API: Änderungen an Klassen oder Methoden können zu Funktionsverlust oder Abstürzen führen.
* Der Datenverbrauch zählt den gesamten Verkehr des Macs über die Verbindung und kann vom Zähler des Mobilfunkanbieters abweichen. Verkehr während die App nicht läuft, wird nicht gezählt.
* Tailscale: Ändert sich der Status ohne Netzwerkänderung (z. B. Warnung oder Exit-Node offline), zeigt das Menüleisten-Symbol das bis zu etwa 35 s später. Steht das Symbol auf „Aus“, aktualisiert sich der Status erst beim Öffnen des Menüs.
* Tailscale: „Trennen“ kann fehlschlagen, wenn Tailscale eine Bestätigung verlangt (z. B. bei aktiver Tailscale-SSH-Sitzung); die Meldung wird angezeigt.
* Tailscale: Nach einem Neustart kann es bis zu etwa 35 s dauern, bis HotspotStatus ein abgeschaltetes Tailscale bemerkt und wieder verbindet. Dafür muss HotspotStatus bei der Anmeldung starten.
* Tailscale: Anmeldung und Kontowechsel laufen weiter über die Tailscale-App („Tailscale öffnen“).

## Für 4.1 vorgesehen

* Lokalisierung: Deutsch bei deutscher App-Sprache, ansonsten Englisch.
* macOS liefert Netztyp, Balken und Akku des iPhones nicht immer, obwohl der Hotspot verbunden ist (am 22.12.2026 beobachtet, auch mit Version 4.0). Die App zeigt dann den WLAN-Empfang zum iPhone.
* Bei manchen Starts steht einmal „It's not legal to call -layoutSubtreeIfNeeded on a view which is already being laid out“ im Systemprotokoll. Das kommt aus AppKit (macOS 27.3): Es ändert die Fenstergröße des Menüleisten-Eintrags mitten in seinem eigenen Layout; im Aufrufweg steht kein Code dieser App. Auch eine Test-App nur mit festem Text löst die Meldung aus. Sichtbare Folgen sind nicht bekannt.
