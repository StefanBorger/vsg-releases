-- VSG-Server einrichten (Schritt 1 der Umstellung "App ohne Tailscale").
-- Einmal in der Datenbank vsg-db ausfuehren, als Benutzer mit dem Recht, Rollen anzulegen (z. B. postgres):
--   psql -h 192.168.178.103 -U postgres -d vsg-db -v pw="'GEHEIMES-PASSWORT'" -f vsg-server-einrichten.sql
-- Das Installationsskript (install.sh) erzeugt das Passwort selbst und ruft das so auf.
-- Darf mehrmals laufen (legt nur Fehlendes an, setzt das Passwort neu).
--
-- Die Rolle vsg-server
--   - erbt alle Rechte von vsg-user (lesen, Ergebnisse einfuegen, Verein eintragen) -> Tablet/Handy-Funktionen
--   - darf zusaetzlich die drei api_-Tabellen schreiben (Geraete, Einmal-Codes, Sitzungen)
--   - darf KEINE Tabellen anlegen oder aendern (das bleibt bei vsg-admin / VSG Desktop zu Hause).
--   - ab Server 0.2.0 / VSG Desktop 1.57: darf alle Daten lesen, anlegen, aendern und loeschen, damit VSG Desktop
--     ueber den Server arbeiten kann. Wer was darf, prueft der Server je Benutzer (server/src/api_desktop.cpp).
--     VSG Desktop vergibt diese Rechte auch selbst bei jeder Anmeldung mit vsg-admin (src/database_grants.cpp).

\set ON_ERROR_STOP on

SELECT format('CREATE ROLE %I LOGIN', 'vsg-server')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vsg-server') \gexec
ALTER ROLE "vsg-server" LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT PASSWORD :pw;
GRANT "vsg-user" TO "vsg-server";

-- Tabellen gehoeren vsg-admin wie alle anderen (VSG Desktop legt sie ab Version 1.56 genauso an)
SET ROLE "vsg-admin";

CREATE TABLE IF NOT EXISTS api_geraet (
    id BIGSERIAL PRIMARY KEY,
    art TEXT NOT NULL CHECK (art IN ('tablet', 'handy', 'desktop')),
    name TEXT NOT NULL,
    geraetecode TEXT,
    modell TEXT,
    schluessel_hash TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL DEFAULT 'freigegeben' CHECK (status IN ('freigegeben', 'gesperrt', 'ersetzt')),
    angelegt_am TIMESTAMPTZ NOT NULL DEFAULT now(),
    angelegt_von TEXT,
    zuletzt_am TIMESTAMPTZ,
    zuletzt_ip TEXT,
    app_version TEXT,
    bemerkung TEXT,
    geprueft_am TIMESTAMPTZ,
    geprueft_von TEXT);
CREATE INDEX IF NOT EXISTS api_geraet_code_idx ON api_geraet (geraetecode);

CREATE TABLE IF NOT EXISTS api_einrichtung (
    id BIGSERIAL PRIMARY KEY,
    code_hash TEXT NOT NULL UNIQUE,
    art TEXT NOT NULL CHECK (art IN ('tablet', 'handy', 'desktop')),
    name TEXT NOT NULL,
    angelegt_am TIMESTAMPTZ NOT NULL DEFAULT now(),
    angelegt_von TEXT,
    gueltig_bis TIMESTAMPTZ NOT NULL,
    benutzt_am TIMESTAMPTZ,
    geraet_id BIGINT REFERENCES api_geraet(id) ON DELETE SET NULL);

CREATE TABLE IF NOT EXISTS api_sitzung (
    token_hash TEXT PRIMARY KEY,
    geraet_id BIGINT NOT NULL REFERENCES api_geraet(id) ON DELETE CASCADE,
    benutzer_id BIGINT NOT NULL REFERENCES benutzer(id) ON DELETE CASCADE,
    angelegt_am TIMESTAMPTZ NOT NULL DEFAULT now(),
    gueltig_bis TIMESTAMPTZ NOT NULL,
    zuletzt_am TIMESTAMPTZ);

RESET ROLE;

-- Rechte des Servers auf seine Tabellen (lesen hat er ueber vsg-user schon)
GRANT SELECT, INSERT, UPDATE ON api_geraet, api_einrichtung TO "vsg-server";
GRANT SELECT, INSERT, UPDATE, DELETE ON api_sitzung TO "vsg-server";
GRANT USAGE, SELECT ON SEQUENCE api_geraet_id_seq, api_einrichtung_id_seq TO "vsg-server";
-- vsg-user (Tablet direkt) darf die Schluessel-Tabellen NICHT lesen
REVOKE ALL ON api_geraet, api_einrichtung, api_sitzung FROM "vsg-user";
-- VSG Desktop ueber den Server (ab 0.2.0): Daten ja, Tabellen anlegen/aendern nein
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO "vsg-server";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO "vsg-server";
