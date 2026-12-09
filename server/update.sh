#!/bin/bash
# Holt eine neue Version des VSG-Servers aus github.com/StefanBorger/vsg-releases (Ordner server/),
# prueft die SHA-256-Pruefsumme aus version.json, tauscht das Programm und startet den Dienst neu.
# Ab 0.9.0 holt es auch das Hilfsprogramm vsg-erkennung (Treffererkennung fuer die iPhone-Web-App) samt der
# Bibliothek libqt6gui6 - das geschieht bei jedem Lauf, auch wenn der Server selbst schon aktuell ist.
# Laeuft jede Nacht (vsg-server-update.timer); von Hand: sudo /opt/vsg-server/update.sh
set -euo pipefail
BASE="https://raw.githubusercontent.com/StefanBorger/vsg-releases/main/server"
DIR=/opt/vsg-server
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

field() { sed -n "s/.*\"$1\" *: *\"\\([A-Za-z0-9._-]*\\)\".*/\\1/p" "$TMP/version.json" | head -1; }

curl -fsSL --max-time 60 "$BASE/version.json" -o "$TMP/version.json"
NEW=$(field version)
SHA=$(field sha256)
FILE=$(field datei)
if [ -z "$NEW" ] || [ -z "$SHA" ] || [ -z "$FILE" ]; then
    echo "version.json unvollstaendig"; exit 1
fi

# --- Hilfsprogramm vsg-erkennung (Fehler hier halten das Server-Update nicht auf; wegen "||" gilt set -e in der
#     Funktion nicht, darum jeder Schritt mit "|| return 1") ---
erkennung() {
    local efile esha
    efile=$(field erkennung); esha=$(field erkennung_sha256)
    [ -n "$efile" ] && [ -n "$esha" ] || return 0
    # braucht Qt Gui (QImage); Debian 13 heisst das Paket libqt6gui6t64 oder libqt6gui6
    if ! ldconfig -p 2>/dev/null | grep -q 'libQt6Gui\.so\.6'; then
        local p c
        for p in libqt6gui6t64 libqt6gui6; do
            c=$(LC_ALL=C apt-cache policy "$p" 2>/dev/null | sed -n 's/^ *Candidate: *//p' | head -1)
            if [ -n "$c" ] && [ "$c" != "(none)" ]; then
                DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$p" >/dev/null && echo "installiert: $p"
                break
            fi
        done
    fi
    # nur pruefen, ob die vorhandene schon die neue ist (mit --quiet schrieb sha256sum dabei "FEHLSCHLAG", obwohl alles gut ist)
    if [ -x "$DIR/vsg-erkennung" ] && echo "$esha  $DIR/vsg-erkennung" | sha256sum -c --status 2>/dev/null; then
        return 0
    fi
    curl -fsSL --max-time 300 "$BASE/$efile" -o "$TMP/vsg-erkennung" || return 1
    echo "$esha  $TMP/vsg-erkennung" | sha256sum -c --quiet || return 1
    chmod 755 "$TMP/vsg-erkennung" || return 1
    "$TMP/vsg-erkennung" --version >/dev/null || return 1   # startet es (Bibliotheken da)?
    install -m 755 "$TMP/vsg-erkennung" "$DIR/vsg-erkennung.neu" || return 1
    mv -f "$DIR/vsg-erkennung.neu" "$DIR/vsg-erkennung" || return 1
    echo "vsg-erkennung aktualisiert ($efile)."
}
erkennung || echo "vsg-erkennung konnte nicht aktualisiert werden (naechster Versuch beim naechsten Lauf)."

CUR=$("$DIR/vsg-server" --version 2>/dev/null | awk '{print $NF}' || echo 0)
if [ "$(printf '%s\n%s\n' "$CUR" "$NEW" | sort -V | tail -1)" = "$CUR" ]; then
    echo "VSG-Server $CUR ist aktuell."; exit 0
fi
curl -fsSL --max-time 300 "$BASE/$FILE" -o "$TMP/vsg-server"
echo "$SHA  $TMP/vsg-server" | sha256sum -c --quiet
chmod 755 "$TMP/vsg-server"
"$TMP/vsg-server" --version >/dev/null   # startet das neue Programm ueberhaupt?
cp -f "$DIR/vsg-server" "$DIR/vsg-server.alt" 2>/dev/null || true
install -m 755 "$TMP/vsg-server" "$DIR/vsg-server.neu"
mv -f "$DIR/vsg-server.neu" "$DIR/vsg-server"
for f in update.sh vsg-server-einrichten.sql; do
    curl -fsSL --max-time 60 "$BASE/$f" -o "$TMP/$f" && install -m 755 "$TMP/$f" "$DIR/$f" || true
done
systemctl restart vsg-server
sleep 3
if ! systemctl is-active --quiet vsg-server; then
    echo "Neue Version startet nicht, zurueck auf $CUR"
    mv -f "$DIR/vsg-server.alt" "$DIR/vsg-server"
    systemctl restart vsg-server
    exit 1
fi
echo "VSG-Server von $CUR auf $NEW aktualisiert."
