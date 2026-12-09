# 117 — Referenz: jede Stellschraube an einer Stelle

Status: maßgeblich, 2026-12-04.  Anlass: ein Abgleich von Code und Spec (Frage des Betreibers:
*„gibt es Features, von denen man nichts wissen kann, außer man hat sie im Code gelesen?"*).
Die Begründungen stehen in den Fachkapiteln; dieses Kapitel ist das **Verzeichnis**: jedes
Programm, jeder Schalter, jede Umgebungsvariable, jede RPC und jeder REST-Pfad, den der Code
kennt — mit Vorgabe und Verweis.

- **F117-1** Was hier fehlt, gibt es nicht.  Wer im Code ein Flag (ein Feld eines
  `sys.arg_dump`-Modells), eine Umgebungsvariable, eine RPC (`disp.register`), einen REST-Pfad
  (`srv.route`) oder einen Konfigurationsschlüssel (`unknown_keys` in `casc_reader.aiml`)
  hinzufügt, trägt ihn **im selben Commit** hier ein und im Fachkapitel.
- **F117-2** Nicht aufgeführt sind Namen, die der Code nur **weiterreicht** (die Schalter von
  `bwrap`, die Variablen, die ein Schritt aus seinem Image erbt) und reine Testschalter der
  Prüfskripte unter `test/` — die stehen im Kopf des jeweiligen Skripts.

## 117.1 Programme

| Programm | Quelle (`exodus-*.json`) | Zweck | Kapitel |
|---|---|---|---|
| `cosmosd` | `sources/server/daemon_main.aiml` (`exodus-cosmosd.json`) | der Server: Zustand, RPCs, Zuteilung | 93, 101, 112 |
| `cosmos-api` | `sources/api/api_main.aiml` (`exodus-api.json`) | REST-Gateway vor `cosmosd` | 111 §111.8 |
| `agent` | `sources/agent/agent_main.aiml` (`exodus-agent.json`) | führt Schritte und Dienst-Kopien aus | 90, 101, 103, 116 |
| `cosmos-svcproxy` | `sources/proxy/svc_proxy.aiml` (`exodus-svcproxy.json`) | Weiterleiter eines festen Dienst-Ports | 116 §116.12 |
| `cosmos-rt` | `sources/runtime/rt_main.aiml` | eigene Container-Runtime | 110 |
| `cosmos-oci` | `sources/runtime/rt_oci_main.aiml` | Schichten ⇄ OCI-Abbild | 110 §110.25 |
| `cosmos-kontor` | `sources/registry/registry_main.aiml` (`exodus-kontor-client.json`) | OCI-Layout zu kontor und zurück | 111 §111.9 |
| `static` | `sources/client/web/static_main.aiml` (`exodus-static.json`) | liefert den WASM-Client aus | 103, 104 |
| `client` / `client_native` | `sources/client/main.aiml` | Oberfläche (Browser / nativ) | 104–107 |
| `controller` | `sources/server/controller_main.aiml` (`exodus-controller.json`) | **Altpfad**: TCP-Controller für einen einzelnen dauerhaften Job (vor AP1, Kapitel 90); heute nur noch in `run_web.sh`-Hinweisen | 90 |
| `server` | `sources/server/server_main.aiml` (`exodus-server.json`) | **Altpfad**: legt den Demo-Cluster an und führt einen Abgleich aus | 102 |
| `cosmos_console_offer` | `sources/console/console_offer.aiml` | Angebots-Bibliothek der Skript-Konsole | 108 |
| `purge_demo`, `show_state` | `tools/*.aiml` | Wartung: Demo-Daten entfernen, Zustand ausgeben | 102, 110 |
| `ui_shot`, `pipe3d_shot` | `exodus-ui-shot.json`, `exodus-pipe3d.json` | Bildschirmfotos für `doc/spec/ui/shots` | 107, 97 |
| `cosmosctl` | `deploy/server/libexec/cosmosctl` (Shell) | Bedienung über REST auf dem Server | 112, §117.7 |

## 117.2 Schalter

Alle Programme außer `cosmosctl` und den Skripten lesen ihre Schalter mit `sys.arg_dump`: jedes
Feld des Modells ist ein Schalter `--feld-name <wert>` (Unterstrich → Bindestrich).

**`cosmosd`** (`DaemonCfg`) — ohne Schalter läuft der Dienst; jeder dieser Schalter macht
stattdessen eine **Betriebshandlung** bei gestopptem Dienst und endet (F108-3).

| Schalter | Vorgabe | Wirkung | Kapitel |
|---|---|---|---|
| `--grant-email <konto> --grant-level <n>` | — | Freigabe eines Kontos setzen (1 = Admin … 255, 0 = niemand) | 108 F108-3 |
| `--mint-token <etikett>` | — | Agent-Token prägen; Geheimnis einmal auf stdout | 110, 90 §AP1.9 |
| `--add-user <e-mail> --add-user-pw <pw> [--add-user-nick <n>]` | — | Konto anlegen | 110 §110.22 |
| `--spawn-agent <id> [--spawn-limit-mb <n>]` | 256 MB | Agenten in einem `cosmos-rt`-Container starten | 110 §110.17 |

**`agent`** (`AgentCfg`)

| Schalter | Vorgabe | Wirkung | Kapitel |
|---|---|---|---|
| `--exec-url <ws(s)://…>` | `""` | Server-Adresse; leer = Altpfad gegen `controller` über TCP | 90 |
| `--agent-id <id>` | `agent-1` | Kennung; zählt auch als Etikett | 103 F103-3 |
| `--labels <a,b,…>` | `""` | Etiketten, nach denen Schritte und Dienste zugeteilt werden | 101, 116 F116-3 |
| `--agent-token <t>` / `--agent-token-file <f>` | — | Enrollment-Token; dritte Quelle `COSMOS_AGENT_TOKEN` | 90 §AP1.9 |
| `--verify-isolation 1` | 0 | Selbsttest des Sandkastens statt Dienst | 91, 94, 112 F112-9 |
| `--bwrap-path <pfad>` | `/opt/cosmos/bwrap` | die mitgelieferte bwrap-Kopie | 94, 112 |
| `--work-root <dir>` | `steps` | Arbeitsverzeichnis der Schritte (Dienste: `<work-root>/services/`) | 110 F110-56 |
| `--in-container 1` | 0 | der Agent läuft im Container; Schritt ohne eigenen Sandkasten | 110 F110-62 |
| `--image <name>` | `""` | in welchem Abbild der Agent läuft | 110 F110-73 |
| `--shares <name:/ziel:modus,…>` | `""` | Freigaben des Wirts im Container | 110 §110.35 |
| `--require-check <spec>` | `""` | nur die Vorbedingung prüfen und enden | 110 F110-109 |
| `--service-slots <n>` | 4 | gleichzeitige Dienst-Kopien; 0 = keine Dienste | 116 F116-2 |
| `--advertise <host>` | `$HOSTNAME` | unter welchem Namen andere Agenten die Kopien erreichen | 116 F116-29 |
| `--svc-proxy <pfad>` | `/opt/cosmos/cosmos-svcproxy` | Programm des Weiterleiters | 116 F116-30 |
| `--port <n>` | 19870 | nur Altpfad (`--exec-url` leer): Port des `controller` | 90 |
| `--stop-after <n>` | 0 | nach `n` Läufen enden (Prüfschalter); 0 = nie | — |

**`cosmos-svcproxy`** (`ProxyCfg`): `--listen <port> --targets <datei>`.  Beide Pflicht.  Die
Zieldatei schreibt der Agent (`<work-root>/services/proxy/<port>.targets`, eine Zeile
`host:port` je bereiter Kopie).  Rückgabe 98 = Port belegt (F116-31).

**`cosmos-rt`** (`RtArgs`)

| Schalter | Vorgabe | Wirkung |
|---|---|---|
| `--bundle <dir>` | — | OCI-Bundle, das gestartet wird (Pflicht) |
| `--limit-mb <n>` | 0 | Speichergrenze der cgroup; 0 = keine |
| `--pids <n>` | 0 | Prozessgrenze; 0 = keine |
| `--cpu <n>` | 0 | Kerngrenze; 0 = keine (F110-92) |
| `--group <name>` | `cosmos-rt` | Name der cgroup unter der delegierten Wurzel |
| `--build 1` | 0 | Bau-Container: Capabilities im Namespace behalten (apt/dpkg) |
| `--nested 1` | 0 | Nutzlast sperrt selbst ein (Agent + bwrap); seccomp lässt mount/unshare/pivot_root zu (F110-58) |
| `--quiet 1` | 0 | keine Fortschrittszeilen |

**`cosmos-oci`** (`OciArgs`): `--layers <run>/layers --image <layout>` (Schichten → Abbild),
`--cut <dir> --image <layout>` (ein Verzeichnis → Abbild), `--image <layout> --bundle <dir>`
(Abbild → Bundle); dazu `--ref-name` (Vorgabe `latest`), `--arch` (`amd64`), `--work`
(`logs/oci_work`), `--quiet`.  §110.25.

**`cosmos-kontor`** (`RegArgs`): `--mode push|pull --layout <dir> --url <kontor> --ref
<repo>:<tag>|<repo>@sha256:<hex>`, Token aus `--token-file <f>` oder `--token-env <VAR>`
(Vorgabe-Variable `COSMOS_KONTOR_TOKEN`), beim Push `--artifact-type <typ>`.  Ausgabe: die
Manifest-Digest, eine Zeile.  §111.9.

**`controller`** (Altpfad, `ControllerCfg`): `--port` (19870), `--job-id` (`job-1`),
`--command` (`echo hello`), `--exit-when-done 1`.

## 117.3 Umgebungsvariablen

**`cosmosd`**

| Variable | Vorgabe | Wirkung | Kapitel |
|---|---|---|---|
| `COSMOS_BIND` | `ws://0.0.0.0:8765` | Adresse des Dienstes; `wss://…` mit TLS | 112 |
| `COSMOS_TLS_CERT`, `COSMOS_TLS_KEY` | — | Zertifikat/Schlüssel für `wss://` | architecture §7 |
| `COSMOS_LOG_FILE` | — | jede Logzeile zusätzlich an diese Datei anhängen | — |
| `AIONDB_PATH` | aiml-Vorgabe | Ort der Datenbank (KV-Speicher); `cosmosd --grant-…` muss denselben sehen | 112 |
| `COSMOS_CASC` | — | Konfigurationsdatei, beim Start angewendet; Fehler hält den Start an | 111 §111.1 |
| `COSMOS_CASC_ROOT` | `.` | Bezugsverzeichnis relativer `catalog.from_dir`-Pfade | 111 §111.4 |
| `COSMOS_SEED_DEMO` | 0 | 1 = erfundene Demo-Workloads anlegen | 116 F116-19 |
| `COSMOS_UFO` | `ufo` aus `PATH` | ufo-Programm für Git-Spiegel | 114 F114-4 |
| `COSMOS_RT_AUTOSCALE`, `COSMOS_RT_MAX`, `COSMOS_RT_LABELS`, `COSMOS_RT_LIMIT_MB`, `COSMOS_RT_IMAGE`, `COSMOS_RT_IMAGES`, `COSMOS_RT_SHARES`, `COSMOS_RT_SRC`, `COSMOS_RT_GIT_CRED` | aus | Container-Agenten, die der Server selbst startet | 110 §110.19, §110.31 |
| `COSMOS_RT_TEMPLATE` | `deploy/rt_template` | Bundle-Vorlage für `--spawn-agent` und Autoscale | 110 §110.17 |
| `COSMOS_RT_BINARY` | `./cosmos-rt` | Runtime-Programm für `--spawn-agent` und Autoscale | 110 §110.17 |
| `COSMOS_RT_URL` | `ws://127.0.0.1:8765` | Adresse, mit der sich ein per `--spawn-agent` gestarteter Agent meldet | 110 §110.17 |
| `COSMOS_AGENT_BINARY`, `COSMOS_AGENT_RUNTIME`, `COSMOS_PROV_*` | — | Agenten-Einrichtung über SSH | 94 |
| `COSMOS_CONSOLE_AIML` | `$AIML`, sonst `aiml` | Compiler der Skript-Konsole | 108 |
| `COSMOS_CONSOLE_EXPORTS` | `deploy/clearance/console_exports.txt` | Liste der freigegebenen Symbole | 108 |
| `COSMOS_CONSOLE_PREAMBLE` | `deploy/clearance/console_preamble.aiml` | Vorspann jedes Konsolenskripts | 108 |
| `COSMOS_CONSOLE_LIB` | `libcosmos_console_offer.so` | Angebots-Bibliothek | 108 §11 |
| `COSMOS_CONSOLE_SNAPSHOT` | `console_snapshot.txt` | Schnappschuss, aus dem das Angebot liest | 108 §11 |
| `COSMOS_CONSOLE_WORK` | `console_runs` | Arbeitsverzeichnis je Konsolenlauf | 108 |

**`cosmos-api`**: `COSMOS_API_HOST` (Vorgabe `0.0.0.0`; auf dem Server `127.0.0.1`, F112-4),
`COSMOS_API_PORT` (8090), `COSMOS_API_UPSTREAM` (`ws://127.0.0.1:9100`).

**`agent`**: `COSMOS_AGENT_TOKEN` (dritte Token-Quelle), `HOSTNAME` (Vorgabe von `--advertise`).

**`static`**: `COSMOS_STATIC_PORT` (8080, mit TLS 8443), `COSMOS_TLS_CERT`/`COSMOS_TLS_KEY`
(→ HTTPS, und die Serverliste nennt `wss://`), `COSMOS_BIND` (nur der **Port** daraus geht in
die Serverliste), `COSMOS_SERVERS` (fertige JSON-Serverliste statt der berechneten).

**`client` (nativ)**: `COSMOS_SERVER` — Server-Adresse (Vorgabe `ws://127.0.0.1:8765`).  Im
Browser folgt die Adresse der Seite.

**Was ein Prozess von cosmos bekommt** (gesetzt, nicht gelesen):

| Variable | Wer bekommt sie | Inhalt | Kapitel |
|---|---|---|---|
| `COSMOS_SERVICE`, `COSMOS_REPLICA`, `COSMOS_AGENT` | jede Dienst-Kopie und ihre Prüfung | Dienstname, Schlüssel `<dienst>/<n>`, Agent-Kennung | 116 §116.2 |
| `COSMOS_PORT` | Dienst-Kopie mit `port > 0` | eigener Port der Kopie (20000–29999) | 116 F116-28 |
| `COSMOS_STEP_CMD` | Schritt-Hülle (intern) | der Befehl der Stufe; die Hülle ruft `/bin/sh -lc "$COSMOS_STEP_CMD"` | 103 |
| `UFO_HTTP_TOKEN` | `ufo` des Git-Spiegels | `config.git.token`, nie auf der Kommandozeile | 114 |
| `COSMOS_CONSOLE_ACTOR`, `COSMOS_CONSOLE_SNAPSHOT`, `AIML_CLEARANCE`, `AIML_EXPORTS`, `AIML_STATIC_CLEARANCE`, `LD_PRELOAD` | Konsolenlauf | wer ausführt, Schnappschuss, Freigabe | 108 |
| `TZ`, `LANG`, `LD_LIBRARY_PATH` | Schritte | feste Umgebung des Sandkastens | 103 |
| Secrets der Stufe | Schritte | nach `secrets:` der Stufe | 115 |
| `/ws/git-credentials` (Datei, keine Variable) | Schritte, wenn `COSMOS_RT_GIT_CRED` gesetzt ist | Git-Zugang, nur lesbar eingehängt | 110 |

## 117.4 RPCs (WebSocket, `cosmosd`)

Jede RPC ist auch der Name, den eine Rolle in `config.roles[].may` nennt (§111.3).

| Gruppe | RPCs | Kapitel |
|---|---|---|
| Konto (Selbstbedienung) | `submit_login`, `submit_register`, `validate_token`, `logout`, `set_nickname`, `change_password`, `change_email`, `my_clearance`, `may_call` | 93, 111 §111.3 |
| Freigaben | `list_users`, `set_user_level` | 108 |
| Identität | `saml_begin`, `saml_finish` | 111 §111.5 |
| API-Tokens | `create_api_token`, `list_api_tokens`, `revoke_api_token` | 111 |
| Konsole | `console_exec` | 108 |
| Cluster lesen | `get_cluster`, `subscribe_cluster`, `subscribe_agents` | 99, 104 |
| Jobs | `save_job`, `set_job_params`, `run_job` | 106 |
| Läufe | `run_pipeline`, `pause_run`, `resume_run`, `step_run`, `rewind_run`, `set_break`, `clear_break`, `read_run_output`, `get_run_info` | 96, 101, 107 §107.1d |
| Konfiguration | `config_plan`, `config_apply`, `config_read` | 111 §111.1 |
| Ökosystem | `kontor_event`, `list_campaigns`, `github_event` | 111 §111.6, 114 |
| Agenten-Tokens | `create_agent_token`, `list_agent_tokens`, `revoke_agent_token` | 90 §AP1.9 |
| Einrichtung | `provision_agent`, `provision_status`, `deprovision_agent` | 94 |
| Agent ↔ Server | `agent_register`, `agent_heartbeat`, `run_on_agent`, `command_output`, `command_result` | 90 |
| Schritte | `claim_step`, `renew_lease`, `report_step`, `release_step` | 101 |
| Dienste (Agent) | `claim_service`, `renew_service`, `report_service`, `service_endpoints` | 116 |
| Dienste (Nutzer) | `apply_service`, `delete_service`, `list_services` | 116 F116-20 |

## 117.5 REST (`cosmos-api`, Präfix `/api/v1`)

Vollständige Tabelle in §111.8; seit 116 gehören dazu `GET /services`, `PUT /services/:name`,
`DELETE /services/:name`.

**`static`** liefert neben den Dateien des Clients:

- `GET /servers.json` — die Serverliste für den Client (aus `COSMOS_SERVERS`, sonst
  dieselbe Herkunft mit dem Port aus `COSMOS_BIND`).
- `POST /log` — die Konsolenausgabe des Browser-Clients; erscheint im Log von `static` mit dem
  Präfix `[BROWSER]`.

## 117.6 Konfigurationsschlüssel (`COSMOS_CASC`)

Erlaubt sind genau diese; jeder andere Schlüssel ist ein Fehler mit Namen (§111.1, „Unbekannte Schlüssel sind Fehler").

| Abschnitt | Schlüssel | Kapitel |
|---|---|---|
| `config` | `roles`, `grants`, `secrets`, `kontor`, `ldap`, `saml`, `git` | 111 §111.2 |
| `role` | `name`, `may` | 111 §111.3 |
| `grant` | `user`, `group`, `role` | 111 §111.3 |
| `secret` | `name`, `file`, `env`, `kind`, `user`, `passphrase`, `cert`, `ca`, `known_hosts` | 115 |
| `kontor` | `url`, `webhook_secret`, `token`, `layer_trust` | 111 §111.6, §111.9 |
| `git` | `webhook_secret`, `token`, `api_url`, `status` | 114 §114.2 |
| `ldap` | `url`, `start_tls`, `user_dn`, `search_base`, `search_filter`, `bind_dn`, `bind_secret`, `group_attr`, `mail_attr` | 111 §111.5 |
| `saml` | `idp_sso_url`, `idp_cert_file`, `sp_entity_id`, `acs_url`, `email_attr`, `group_attr`, `idp_entity_id` | 111 §111.5 |
| `catalog` | `jobs`, `from_dir`, `from_repo` | 111 §111.4, 114 |
| `job` | `name`, `source`, `project`, `interval_s`, `enabled`, `triggers` | 111 §111.4 |
| `from_dir` | `path`, `triggers` | 111 §111.4 |
| `from_repo` | `url`, `branch`, `path`, `triggers` | 114 §114.2 |

Pipelines selbst sind aiml-Quelltext; ihre Schlüssel (`stage`, `image`, `push`, `secrets` …)
definiert aiml `spec/62`, nicht cosmos.

## 117.7 Server-Werkzeuge (`deploy/server/`)

**`install.sh`** (§112.4): `--from <dir>` (Checkout mit den gebauten Programmen; Vorgabe dieses
Repo), `--venv <dir>` (aiml-venv; Vorgabe `$AIML_VENV`), `--kontor-url <url>` (Vorgabe
`https://127.0.0.1:8443`), `--kontor-ca <datei>` (auch für cosmosd: `/etc/cosmos/kontor-ca.pem`,
`AIML_WSS_CA`), `--kontor-issuer-token-file <datei>` (alt: `--kontor-token-file`; das Token, mit
dem cosmosd Run-Zertifikate bestellt, `/etc/cosmos/kontor-issuer.token` 0640; ein altes
`/etc/cosmos-agent/kontor.token` wird gelöscht, §112.10),
`--admin-email <adresse>` (Vorgabe `admin@cosmos.local`), `--no-start`.  `cosmos-svcproxy` wird
mitinstalliert, wenn er im Checkout liegt; fehlt er, gibt es auf dem Knoten keine festen
Dienst-Ports.  **`uninstall.sh`**: `--purge` nimmt auch Daten und Zugänge.

**`/etc/cosmos/cosmos.env`** (von allen drei Einheiten gelesen, kein Geheimnis):
`COSMOS_BIND` (`ws://127.0.0.1:8770`), `COSMOS_API_UPSTREAM` (dasselbe), `COSMOS_API_PORT`
(8771), `COSMOS_AGENT_URL` (`ws://127.0.0.1:8770`), `COSMOS_AGENT_ID` (`kontor-server`),
`COSMOS_AGENT_LABELS` (`kontor-server,x86_64,linux`).  Die letzten drei setzt die
Agent-Einheit in `--exec-url`, `--agent-id`, `--labels` ein.

**`cosmosctl`** (braucht root; liest `/etc/cosmos/api.token`):

| Befehl | Wirkung |
|---|---|
| `status` (Vorgabe) | Einheiten, letzte Anmeldung des Agenten, die letzten fünf Läufe |
| `jobs` | Jobs des Katalogs |
| `run <job-id>` | Job starten; gibt die Lauf-Kennung aus |
| `runs` | alle Läufe (JSON) |
| `wait <run-id> [s]` | warten bis fertig (Vorgabe 1800 s); Rückgabe 0 = erfolgreich |
| `log <run-id>` | Ausgabe der Stufen aus `/var/lib/cosmos/run_logs` |
| `services` | Dienste und ihre Kopien |
| `service-set <name> <kopien> <befehl…>` | Dienst setzen (`restart: always`) |
| `service-rm <name>` | Dienst löschen |
| `api <METHODE> <pfad> [körper]` | beliebiger REST-Aufruf |

Umgebung von `cosmosctl`: `COSMOS_ENV` (`/etc/cosmos/cosmos.env`), `COSMOS_API_TOKEN_FILE`
(`/etc/cosmos/api.token`), `COSMOS_RUN_LOGS` (`/var/lib/cosmos/run_logs`), `COSMOS_API`
(`http://127.0.0.1:<COSMOS_API_PORT>/api/v1`).

## 117.8 Start-Skripte im Repo

- `run_web.sh` — Entwicklung: `cosmosd`, Konsole, `static`; liest die Variablen aus §117.3
  (Konsole, `COSMOS_RT_*`, `COSMOS_STATIC_PORT`, TLS) und `AIONDB_PATH` (Vorgabe `./aiondb`).
- `run_prod.sh [--build | --systemd | --run]` — Betrieb mit Let's-Encrypt-Zertifikat: liest
  `prod.env` (`DOMAIN=…`), Zertifikate aus `/etc/letsencrypt/live/$DOMAIN/`, `cosmosd` auf
  `wss://0.0.0.0:8765`, `static` auf 443.  `--systemd` schreibt Einheiten, `--run` (Vorgabe)
  startet im Vordergrund.  Für den kontor-Server gilt stattdessen 112.
- `run_tests.sh`, `run_e2e_*.sh` — Prüfungen; ihre Variablen (`AIML`, `PORT`, `COSMOSD_BIN` …)
  stehen im Kopf des Skripts (F117-2).
