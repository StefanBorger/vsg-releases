#!/bin/bash
# VSG-Server auf dem Debian-Server (192.168.178.93) installieren oder neu einrichten.
# Als root ausfuehren:
#   curl -fsSL https://raw.githubusercontent.com/StefanBorger/vsg-releases/main/server/install.sh -o install.sh && bash install.sh
#
# Was passiert:
#   1. Pakete (Qt-Bibliotheken, PostgreSQL-Treiber, psql) installieren
#   2. Programm (und ab 0.9.0 das Hilfsprogramm vsg-erkennung) aus vsg-releases holen (Pruefsumme wird geprueft)
#      nach /opt/vsg-server
#   3. Datenbank-Rolle vsg-server mit neuem, zufaelligem Passwort und die api_-Tabellen anlegen
#      (fragt nach dem Passwort eines Datenbank-Administrators, z. B. postgres; es wird nicht gespeichert)
#   4. Einstellungen nach /etc/vsg-server/vsg-server.conf (nur root und der Dienst koennen sie lesen)
#   5. Dienst vsg-server und das naechtliche Update einschalten, Verbindung pruefen
set -euo pipefail

DB_HOST="${DB_HOST:-192.168.178.103}"
DB_PORT="${DB_PORT:-5432}"
DB_NAME="${DB_NAME:-vsg-db}"
PORT="${PORT:-8780}"
BASE="https://raw.githubusercontent.com/StefanBorger/vsg-releases/main/server"
DIR=/opt/vsg-server
CONF_DIR=/etc/vsg-server
CONF="$CONF_DIR/vsg-server.conf"

say() { printf '\n== %s\n' "$*"; }
die() { printf '\nFEHLER: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "Bitte als root ausfuehren (sudo bash install.sh)."

say "1/5 Pakete installieren"
apt-get update -qq
# erstes Paket mit Installationskandidat (Debian 13: libqt6core6t64, aber libqt6network6 / libqt6sql6)
pick() {
    for p in "$@"; do
        c=$(LC_ALL=C apt-cache policy "$p" 2>/dev/null | sed -n 's/^ *Candidate: *//p' | head -1)
        if [ -n "$c" ] && [ "$c" != "(none)" ]; then echo "$p"; return; fi
    done
}
PKGS="curl ca-certificates postgresql-client libqt6sql6-psql"
# Gui (ab 0.9.0) fuer das Hilfsprogramm vsg-erkennung (Treffererkennung der iPhone-Web-App)
for alt in "libqt6core6t64 libqt6core6" "libqt6network6t64 libqt6network6" "libqt6sql6t64 libqt6sql6" "libqt6gui6t64 libqt6gui6"; do
    p=$(pick $alt); [ -n "$p" ] || die "Paket nicht gefunden: $alt"; PKGS="$PKGS $p"
done
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $PKGS >/dev/null
echo "installiert: $PKGS"

say "2/5 Programm holen"
id vsg-server >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin vsg-server
mkdir -p "$DIR"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$BASE/version.json" -o "$TMP/version.json"
SHA=$(sed -n 's/.*"sha256" *: *"\([0-9a-f]*\)".*/\1/p' "$TMP/version.json")
FILE=$(sed -n 's/.*"datei" *: *"\([A-Za-z0-9._-]*\)".*/\1/p' "$TMP/version.json")
curl -fsSL "$BASE/$FILE" -o "$TMP/vsg-server"
echo "$SHA  $TMP/vsg-server" | sha256sum -c --quiet || die "Pruefsumme stimmt nicht."
install -m 755 "$TMP/vsg-server" "$DIR/vsg-server"
EFILE=$(sed -n 's/.*"erkennung" *: *"\([A-Za-z0-9._-]*\)".*/\1/p' "$TMP/version.json")
ESHA=$(sed -n 's/.*"erkennung_sha256" *: *"\([0-9a-f]*\)".*/\1/p' "$TMP/version.json")
if [ -n "$EFILE" ] && [ -n "$ESHA" ]; then
    curl -fsSL "$BASE/$EFILE" -o "$TMP/vsg-erkennung"
    echo "$ESHA  $TMP/vsg-erkennung" | sha256sum -c --quiet || die "Pruefsumme von vsg-erkennung stimmt nicht."
    install -m 755 "$TMP/vsg-erkennung" "$DIR/vsg-erkennung"
    "$DIR/vsg-erkennung" --version || die "vsg-erkennung startet nicht (fehlende Bibliothek?)."
fi
for f in update.sh vsg-server-einrichten.sql vsg-server.service vsg-server-update.service vsg-server-update.timer; do
    curl -fsSL "$BASE/$f" -o "$DIR/$f"
done
chmod 755 "$DIR/update.sh"
"$DIR/vsg-server" --version || die "Das Programm startet nicht (fehlende Bibliothek?)."

say "3/5 Datenbank einrichten ($DB_HOST:$DB_PORT/$DB_NAME)"
if ! timeout 5 bash -c "echo > /dev/tcp/$DB_HOST/$DB_PORT" 2>/dev/null; then
    die "Die Datenbank $DB_HOST:$DB_PORT ist von hier nicht erreichbar (Firewall oder listen_addresses in postgresql.conf)."
fi
NEWPW=0
if [ -f "$CONF" ] && grep -q '^passwort=' "$CONF" && [ "${NEUES_PASSWORT:-0}" != 1 ]; then
    PW=$(sed -n 's/^passwort=//p' "$CONF")
    echo "Vorhandenes Passwort aus $CONF wird weiter benutzt (neues: NEUES_PASSWORT=1 bash install.sh)."
else
    PW=$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32)
    NEWPW=1
fi
read -r -p "Datenbank-Administrator, der Rollen anlegen darf [postgres]: " ADMIN </dev/tty
ADMIN="${ADMIN:-postgres}"
echo "Jetzt fragt psql nach dem Passwort von $ADMIN (wird nicht gespeichert):"
psql "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$ADMIN sslmode=prefer" -q -v ON_ERROR_STOP=1 \
     -v pw="'$PW'" -f "$DIR/vsg-server-einrichten.sql" \
  || die "Einrichten der Datenbank fehlgeschlagen. Steht in pg_hba.conf auf $DB_HOST eine Zeile fuer 192.168.178.93? (siehe Anleitung)"

say "4/5 Einstellungen schreiben"
mkdir -p "$CONF_DIR"
IP=$(hostname -I | awk '{print $1}')
OLD_URL=$( [ -f "$CONF" ] && sed -n 's/^oeffentliche_adresse=//p' "$CONF" || true )
# Mit Tailscale Funnel (https) reicht 127.0.0.1: dann ist der Dienst im Heimnetz nicht ohne HTTPS erreichbar (ab 0.2.1)
case "$OLD_URL" in
    https://*) ADDR=127.0.0.1 ;;
    *) ADDR=$( [ -f "$CONF" ] && sed -n 's/^adresse=//p' "$CONF" || true ); ADDR=${ADDR:-0.0.0.0} ;;
esac
umask 027
cat > "$CONF" <<CONF
# VSG-Server - nur root und der Dienst duerfen diese Datei lesen (enthaelt das Datenbank-Passwort)
[datenbank]
host=$DB_HOST
port=$DB_PORT
name=$DB_NAME
benutzer=vsg-server
passwort=$PW
ssl=prefer

[server]
# 0.0.0.0 = auch im Heimnetz erreichbar (vor Tailscale Funnel), 127.0.0.1 = nur ueber Funnel
adresse=$ADDR
port=$PORT
# Adresse fuer die Geraete; nach dem Einschalten von Tailscale Funnel die https-Adresse eintragen
oeffentliche_adresse=${OLD_URL:-http://$IP:$PORT}
CONF
chown root:vsg-server "$CONF"
chmod 640 "$CONF"
chown root:vsg-server "$CONF_DIR"; chmod 750 "$CONF_DIR"

say "5/5 Dienst starten"
cp "$DIR/vsg-server.service" "$DIR/vsg-server-update.service" "$DIR/vsg-server-update.timer" /etc/systemd/system/
systemctl daemon-reload
"$DIR/vsg-server" --konfig "$CONF" --pruefen || die "Pruefung fehlgeschlagen (siehe oben)."
systemctl enable --now vsg-server.service vsg-server-update.timer >/dev/null
systemctl restart vsg-server
sleep 2
systemctl is-active --quiet vsg-server || die "Dienst laeuft nicht: journalctl -u vsg-server -n 30"
curl -fsS "http://127.0.0.1:$PORT/v1/status"; echo
cat <<DONE

Fertig. Der VSG-Server laeuft im Heimnetz unter  http://$IP:$PORT/v1/status
  Protokoll ansehen:     journalctl -u vsg-server -f
  Pruefen:               $DIR/vsg-server --konfig $CONF --pruefen
  Update von Hand:       $DIR/update.sh   (sonst jede Nacht um 3:30)
  Geraet einrichten:     $DIR/vsg-server --konfig $CONF --einrichtungscode handy "Handy S25"
$( [ "$NEWPW" = 1 ] && echo "Das Datenbank-Passwort von vsg-server steht nur in $CONF." )
DONE
