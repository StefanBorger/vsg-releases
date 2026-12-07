# VSG Releases

Fertige Programme fuer das automatische Update (der Quellcode liegt in privaten Repos).

- `app/`: Tablet-App Scheibenauswertung (APK), `version.json` und Dokumentation
- `handy/`: Handy-Variante VSG Handy (APK) und `version.json` (ab 2.49), `iPhone-Anleitung.pdf` und `Android-WebApp-Anleitung.pdf` fuer VSG Handy als Web-App des VSG-Servers (iPhone bzw. Android-Chrome)
- `desktop/`: VSG Desktop fuer Windows (ZIP, einfach entpacken) und `version.json`
- `server/`: VSG-Server fuer den Debian-Server im Heimnetz (Linux x86_64), `install.sh`, `version.json`; aktualisiert sich jede Nacht selbst

App und Desktop pruefen beim Start die jeweilige `version.json` und bieten neuere Versionen zur Installation an.