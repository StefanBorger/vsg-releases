#!/bin/bash
# Holt eine neue Version des VSG-Servers aus github.com/StefanBorger/vsg-releases (Ordner server/),
# prueft die SHA-256-Pruefsumme aus version.json, tauscht das Programm und startet den Dienst neu.
# Laeuft jede Nacht (vsg-server-update.timer); von Hand: sudo /opt/vsg-server/update.sh
set -euo pipefail
BASE="https://raw.githubusercontent.com/StefanBorger/vsg-releases/main/server"
DIR=/opt/vsg-server
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

curl -fsSL --max-time 60 "$BASE/version.json" -o "$TMP/version.json"
NEW=$(sed -n 's/.*"version" *: *"\([0-9.]*\)".*/\1/p' "$TMP/version.json")
SHA=$(sed -n 's/.*"sha256" *: *"\([0-9a-f]*\)".*/\1/p' "$TMP/version.json")
FILE=$(sed -n 's/.*"datei" *: *"\([A-Za-z0-9._-]*\)".*/\1/p' "$TMP/version.json")
CUR=$("$DIR/vsg-server" --version 2>/dev/null | awk '{print $NF}' || echo 0)
if [ -z "$NEW" ] || [ -z "$SHA" ] || [ -z "$FILE" ]; then
    echo "version.json unvollstaendig"; exit 1
fi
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
