# 112 — cosmos auf dem kontor-Server: ein Dienst, ein Agent, ein Blob für alle

**Auftrag (User, 2026-11-25):** *„ich habe jetzt das zielbild, dass wir cosmos auf dem selben
server wie kontor laufen lassen und pipelines laufen lassen, die z.b. die pipeline schritte
hochladen, z.b. für aiml, dann brauchen die anderen runner nur noch diesen blob downloaden"* —
*„nein nur cosmos soll auf dem server laufen und einen agenten verbinden"*.

**Nachtrag 2026-12-09:** Das pauschale kontor-Token der Schritte (`/etc/cosmos-agent/kontor.token`,
alte F112-7) ist **abgeschafft**.  Ein Schritt, der hochlädt, bekommt pro Lauf ein kurzlebiges
Client-Zertifikat für mTLS, beschränkt auf den Bereich seines Jobs (§112.10).

**Nachtrag 2026-11-25:** aiml liefert sein Bündel selbst nach kontor (§112.6).  Die
Spiegel-Pipeline `aiml_to_kontor`, mit der cosmos das anfangs übernahm, ist darum
**herausgenommen** (§112.5): der Katalog des Servers ist leer, bis eine eigene Pipeline kommt.

Der Server ist der, auf dem schon kontor (`https://151.80.143.81:8443`) und 9rooms laufen: 2–4
Kerne, kein Platz für einen zweiten Stapel.  Von hier aus ist er nicht erreichbar; darum liegt
alles, was der Betreiber dort ausführt, in diesem Repository (`deploy/server/`), samt einer
Anleitung in einem Stück (`deploy/server/GUIDE.md`), und wird in GitHub Actions auf einem
frischen Ubuntu 24.04 einmal ganz durchgespielt (§112.7).

---

## 112.0 Befunde, bevor gebaut wurde

**F112-1: Es gibt kein öffentliches aiml-Release.**  `v1.0.2.4` ist ein *Entwurf*; ohne Zugang
sieht ihn niemand.  Jeder Runner holt aiml heute über `gh run download` aus dem neuesten grünen
CI-Lauf von `Pymann/aiml` — 129 MB je Lauf und Repository, mit einem GitHub-Token.  Genau das
ersetzt dieses Kapitel: **einmal** holen (cosmos), **einmal** ablegen (kontor), überall von dort
lesen.

**F112-2: Ein Knoten-Agent sieht vom Wirt nur `/usr` und `/etc`.**  Der Sandkasten
(`AgentStep.sandbox_argv`) bindet `/usr` und `/etc` lesend, das Schrittverzeichnis und `/ws`
schreibend, sonst nichts; die Umgebung ist eine Erlaubnisliste (`PATH`, `HOME`, `TMPDIR`, `LANG`,
`TZ`, F103-14).  Freigaben (`shares:`, §110.35) gibt es nur im Container.  Folge:

- Werkzeuge, die Schritte aufrufen, liegen unter **`/usr/local/libexec/cosmos/`** (in `/usr`).
- Zugänge, die Schritte brauchen, liegen unter **`/etc/cosmos-agent/`**, lesbar für die Gruppe
  `cosmos-agent` — der Sandkasten bildet den Dienstnutzer ab, also liest der Schritt sie.
- Was Schritte **nicht** sehen dürfen (Agent-Token, Datenbank von cosmosd, Admin-Zugang), liegt
  **außerhalb** von `/usr` und `/etc` oder ist für `cosmos-agent` nicht lesbar.

**F112-3: Die Browser-Oberfläche lässt sich mit `aiml build` nicht bauen.**  Der WASM-Client
(`exodus-client.json`) braucht emscripten und den alten Bauweg.  Bedient wird der Server darum
über die REST-Schnittstelle (`cosmos-api`, §111.8) und ein kleines Werkzeug (`cosmosctl`), nicht
über den Browser.  Das ist für einen Bau-Server auch die ehrlichere Oberfläche.

**F112-4: `cosmos-api` horchte fest auf `0.0.0.0`**, ohne TLS.  Auf einem Server mit öffentlicher
Adresse wäre das ein offenes Login über Klartext.  → neue Variable **`COSMOS_API_HOST`**
(Vorgabe `0.0.0.0`, damit bestehende Aufrufe gleich bleiben); der Server setzt `127.0.0.1`.

**F112-5: Jobs haben einen Zeitplan** (`interval_s`, doc/spec/106 G2), und der Katalog setzt
ihn (`job: { …, interval_s: n }`, §111.4).  Es braucht keinen systemd-Timer und keinen Cron.

---

## 112.1 Zielbild

```
                       ┌──────────────── kontor-Server (2–4 Kerne) ─────────────────┐
                       │   cosmos-agent ──(Schritte, bwrap)── kontor-blob ──PUT──▶ kontor :8443
                       │      ▲ ws://127.0.0.1:8770                     ▲   /generic/…
                       │   cosmosd ◀── cosmos-api 127.0.0.1:8771 ◀── cosmosctl    │
                       └────────────────────────────────────────────────┼─────┼─────┘
GitHub (Pymann/aiml), CI ── „Put the bundle into kontor" ──PUT──────────┘     │ GET (Token)
                     GitHub-Actions-Runner von cosmos, kontor, ufo ◀──────────┘
                       .github/ci/setup-aiml.sh  (AIML_KONTOR_URL)
```

- **Genau drei Dienste**: `cosmosd`, `cosmos-api`, `cosmos-agent` — kein `static`, kein Client,
  keine Container-Laufzeit (`cosmos-rt`), kein zweiter Agent.
- **Nichts horcht nach außen.**  cosmosd auf `ws://127.0.0.1:8770`, das Gateway auf
  `127.0.0.1:8771`.  Von außen erreichbar bleibt nur kontor, wie bisher.  Wer cosmos von außen
  bedienen will, nimmt einen SSH-Tunnel (Anleitung, Schritt 9).
- **Ports** neben 9rooms (8765/8766/8080) und kontor (8443): 8770 und 8771, beide in
  `/etc/cosmos/cosmos.env` änderbar.

## 112.2 Ablage auf dem Server

| Ort | Eigentümer, Modus | Inhalt | Sieht ein Schritt es? |
|---|---|---|---|
| `/opt/cosmos/bin/` | root, 0755 | `cosmosd`, `cosmos-api`, `agent`, `bwrap` (eigene Kopie) | nein |
| `/opt/cosmos/lib/` | root, 0755 | `libaiml.so` + Ladekette (aus der aiml-venv) | nein |
| `/etc/cosmos/pipelines/` | root, 0755 | die Pipelines des Katalogs (`from_dir`, §112.5); anfangs leer | ja (harmlos) |
| `/etc/cosmos/cosmos.env` | root, 0644 | Ports, Adressen — **kein** Geheimnis | ja (harmlos) |
| `/etc/cosmos/cosmos.yaml` | root, 0644 | Erklärung (Katalog, §111.1) | ja (harmlos) |
| `/etc/cosmos/admin.password`, `api.token` | root, 0600 | Admin-Konto, API-Token für `cosmosctl` | **nein** (0600 root) |
| `/etc/cosmos-agent/kontor.env` | root:cosmos-agent, 0640 | `KONTOR_URL`, `KONTOR_CA` — **kein** Zugang | ja (harmlos) |
| `/etc/cosmos/kontor-issuer.token` | root:cosmos, 0640 | kontor-Token von cosmosd, mit dem es Lauf-Zertifikate anfragt (§112.10) | **nein** (Gruppe `cosmos`) |
| `/var/lib/cosmos/` | cosmos, 0750 | KV von cosmosd, Lauf-Protokolle | nein |
| `/var/lib/cosmos-agent/` | cosmos-agent, 0750 | `agent.token` (0600), `steps/` | nur das eigene Schrittverzeichnis |
| `/usr/local/libexec/cosmos/` | root, 0755 | `kontor-blob` | ja — gewollt |
| `/usr/local/sbin/cosmosctl` | root, 0755 | Bedienung über REST | ja (ohne Token wertlos) |

- **F112-6: Zwei Dienstnutzer.**  `cosmos` (cosmosd, Gateway) und `cosmos-agent` (Agent).
  Schritte laufen als `cosmos-agent` und können darum weder den KV von cosmosd noch das
  Admin-Token lesen.  Ein Nutzer für beides hätte jedem Schritt die Freigabe 1 geschenkt.
- **F112-7: Was ein Schritt liest, ist eine Zusage an alle Pipelines dieses Agenten.**  Darum
  liegt unter `/etc/cosmos-agent/` **kein Zugang** mehr, nur Adresse und CA von kontor.  Das
  frühere `kontor.token` (Rolle `writer`, von jedem Schritt lesbar) ist ersetzt durch ein
  Zertifikat pro Lauf, das nur die Stufen bekommen, die es binden (§112.10).

## 112.3 Die Dienste (systemd)

`deploy/server/systemd/` — feste Pfade, keine Vorlagen; was sich ändert, steht in
`/etc/cosmos/cosmos.env` (`EnvironmentFile=`).

| Einheit | Nutzer | Startet | Schutz |
|---|---|---|---|
| `cosmosd.service` | cosmos | `cosmosd`, `COSMOS_CASC=/etc/cosmos/cosmos.yaml` | `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `NoNewPrivileges`, schreibt nur `/var/lib/cosmos` |
| `cosmos-api.service` | cosmos | `cosmos-api`, `COSMOS_API_HOST=127.0.0.1` | wie oben |
| `cosmos-agent.service` | cosmos-agent | `agent --exec-url $COSMOS_AGENT_URL --agent-id $COSMOS_AGENT_ID --labels $COSMOS_AGENT_LABELS --agent-token-file … --bwrap-path /opt/cosmos/bin/bwrap --svc-proxy /opt/cosmos/bin/cosmos-svcproxy --work-root /var/lib/cosmos-agent/steps` | wie oben, schreibt nur `/var/lib/cosmos-agent`; **`Nice=10`, `CPUWeight=20`, `IOWeight=20`, `MemoryMax=2G`** |

- **F112-8: Der Agent weicht.**  `CPUWeight`/`IOWeight` 20 (Vorgabe 100) heißt: solange kontor
  oder 9rooms rechnen, bekommen sie den Vorrang; ist der Rechner leer, nimmt der Agent alles.  Eine
  harte Obergrenze (`CPUQuota`) hätte auch den leeren Rechner gebremst.  `MemoryMax=2G` begrenzt
  den Schaden eines entgleisten Schritts; wer mehr braucht, setzt es mit `systemctl edit`.
- **F112-9: Fail closed beim Start.**  Eine kaputte Erklärung hält cosmosd an (§111.1) — so
  soll es bleiben.  Der Agent startet erst, nachdem `agent --verify-isolation` mit genau dem
  `bwrap` gelaufen ist, das die Schritte einsperrt (doc/spec/94 Schritt 9, `ExecStartPre=`).
- Ein AppArmor-Profil (`deploy/server/apparmor/cosmos-server`) erlaubt **nur**
  `/opt/cosmos/bin/bwrap` und `/opt/cosmos/bin/agent` das Anlegen von User-Namespaces; das
  systemweite `/usr/bin/bwrap` bleibt unberechtigt (doc/spec/94 Schritt 6).  Kein `sysctl`.

## 112.4 Die Einrichtung (`deploy/server/install.sh`)

Läuft als root, **idempotent** (zweimal ausführen ändert nichts kaputt), **fail closed** (bricht
ein Schritt ab, wird kein Dienst gestartet).  Gebaut wird **nicht** als root: die Binaries baut
der Betreiber vorher als sein Nutzer mit `aiml build` (Anleitung, Schritt 3); das Skript nimmt
sie aus dem Checkout und die Bibliotheken aus der aiml-venv.

1. Pakete: `bubblewrap uidmap apparmor curl ca-certificates jq unzip git`.
2. Nutzer `cosmos`, `cosmos-agent` (System, ohne Shell).  Kein `subuid`-Bereich: ein Knoten-Schritt bildet mit bwrap genau eine Kennung ab.
3. Binaries und Ladekette nach `/opt/cosmos` (root-eigen; der Agent kann sein Programm nicht
   überschreiben).  `cosmos-svcproxy` (116 §116.12) nur, wenn er im Checkout liegt.  `ldd` prüft vorher, dass nichts fehlt.
4. AppArmor-Profil laden.
5. Werkzeuge nach `/usr/local/libexec/cosmos/`, `cosmosctl` nach `/usr/local/sbin/`.
6. `/etc/cosmos/*` und `/etc/cosmos-agent/*` anlegen — **vorhandene Dateien bleiben stehen**
   (Ports, Tokens und Pipelines des Betreibers werden nie überschrieben).  Zugänge kommen aus
   Dateien (`--kontor-token-file`), nie aus Argumenten (Prozessliste).  Was frühere Fassungen
   abgelegt haben und heute nicht mehr gilt, nimmt dieser Schritt weg (F112-16).
7. Dienste anhalten; beim ersten Lauf: Admin-Konto anlegen (`cosmosd --add-user`, Zufallspasswort
   nach `/etc/cosmos/admin.password`), Freigabe 1 setzen, Agent-Token prägen
   (`cosmosd --mint-token`) — Betriebshandlungen bei gestopptem Dienst (F108-3).
8. Einheiten ablegen, `daemon-reload`, cosmosd und Gateway starten, auf `health` warten.
9. Beim ersten Lauf: anmelden, ein API-Token anlegen (`POST /api/v1/tokens`) →
   `/etc/cosmos/api.token`.
10. Agent starten (mit dem Nachweis davor, F112-9) und warten, bis er in `/api/v1/cluster` steht.

Optionen: `--from`, `--venv`, `--kontor-url`, `--kontor-ca`, `--kontor-token-file`,
`--admin-email`, `--no-start` — Vorgaben in 117 §117.7, ebenso die Schlüssel von
`/etc/cosmos/cosmos.env` und die Befehle von `cosmosctl`.

`deploy/server/uninstall.sh` nimmt alles zurück; Daten (`/var/lib/cosmos*`) und Zugänge
(`/etc/cosmos*`) nur mit `--purge`.

## 112.5 Pipelines auf dem Server

Der Katalog liest **`/etc/cosmos/pipelines/`** (`catalog: { from_dir: [ { path: pipelines } ] }`,
§111.4): jede `*.yaml` dort ist ein Job `cat-<dateistamm>`, das Projekt aus der Kopfzeile
`# project: <name>`.  Eine Pipeline hinzufügen heißt: Datei hineinlegen,
`systemctl restart cosmosd`.  Ein Zeitplan (`interval_s`) braucht stattdessen einen
`job:`-Eintrag in `/etc/cosmos/cosmos.yaml`.

Schritte laufen auf dem Knoten-Agenten (kein `image:`, `steplayer: none`, F110-125) und legen
Ergebnisse mit `kontor-blob put <datei> <pfad>` in kontor ab (Pfad unter `/generic/`, Prüfsumme
im Kopf `X-Checksum-Sha256`).

**F112-13: Die Spiegel-Pipeline `aiml_to_kontor` ist herausgenommen.**  Sie holte stündlich den
geprüften CI-Bau von aiml von GitHub und legte ihn unter `aiml/<fassung>/…` und
`aiml/latest.env` in kontor ab.  Seit aiml das selbst tut (§112.6) und die Runner genau diese
Ablage lesen, war sie ein zweiter Weg zum selben Ziel, ein GitHub-Token auf dem Server und ein
stündlicher Lauf mehr.  Weg sind: die Pipeline, `aiml-mirror`, `/etc/cosmos-agent/aiml.env`
und die Option `--github-token-file`.  Zurückholen lässt sie sich aus der Git-Geschichte.
Was sie schon in kontor abgelegt hat, bleibt dort liegen; gelesen wird es von niemandem.

- **F112-16: Eine neue Fassung räumt auf, was sie nicht mehr liefert.**  `install.sh` löscht
  `/etc/cosmos/pipelines/aiml_to_kontor.yaml`, `/usr/local/libexec/cosmos/aiml-mirror` und
  `/etc/cosmos-agent/aiml.env`; der Katalog schaltet den Job `cat-aiml_to_kontor` beim nächsten
  Start ab (nicht mehr erklärt, §111.1; seine Läufe bleiben in der Geschichte).  Eigene
  Pipelines des Betreibers in `/etc/cosmos/pipelines/` bleiben stehen.  Ein
  `/etc/cosmos-agent/github.token` aus einer früheren Fassung bleibt auch stehen (es ist ein
  Zugang des Betreibers), wird aber nicht mehr gebraucht; `install.sh` sagt das.

## 112.6 Die Runner: `setup-aiml.sh` liest kontor

**Nachtrag 2026-11-25:** aiml legt sein Bündel inzwischen **selbst** in kontor ab (aiml
`ci.yml`, „Put the bundle into kontor"): eine venv (`bin/ lib/ env`, ohne Hülle) unter

```
/generic/aiml/<commit-sha>/aiml-x86_64-linux.tar.gz
/generic/aiml/<v*-tag>/aiml-x86_64-linux.tar.gz      (nur Tag-Läufe)
/generic/aiml/latest/aiml-x86_64-linux.tar.gz        (jeder Tag-Lauf schiebt ihn weiter)
```

Das ist die Form, die die Runner lesen — **eine** Ablage, **ein** Schreiber (aiml), **ein**
Leser (`setup-aiml.sh`).

Neue Quelle **vor** den beiden bisherigen, nur wenn `AIML_KONTOR_URL` gesetzt ist:

1. **kontor**: Schlüssel `AIML_RELEASE` (Tag oder Commit), sonst `latest`; das Bündel laden und
   gegen die Prüfsumme prüfen, die kontor im Kopf `X-Checksum-Sha256` mitschickt.  Braucht nur
   `curl` (kein `gh`, kein GitHub-Token).  `AIML_KONTOR_CA` (PEM-**Inhalt**; kontor hat eine
   eigene CA) und `AIML_KONTOR_TOKEN` (nur nötig, wenn kontor anonymes Lesen abschaltet).
2. Release, 3. CI-Lauf — unverändert.

- **F112-14: Fällt kontor aus, fällt der Runner zurück** (`::warning::`), statt rot zu werden:
  kontor ist eine Abkürzung, keine neue Abhängigkeit jedes Builds.  Mit `AIML_KONTOR_STRICT=1`
  scheitert er stattdessen (für die Abnahme, §112.7).
- **F112-15: Was aus dem Netz kommt, wird geprüft, nicht geglaubt.**  Der Schlüssel muss
  `^[A-Za-z0-9._-]+$` sein; eine Antwort ohne Prüfsumme oder mit falscher gilt als Ausfall.
- In GitHub: die Secrets **`KONTOR_URL`** und **`KONTOR_CA`** — dieselben Namen wie in
  `Pymann/aiml`.  kontor verlangt auch fürs Lesen ein Token (gemessen: anonym → 401); die
  Workflows nehmen `AIML_KONTOR_TOKEN` (besser: nur `reader`), sonst `KONTOR_TOKEN`.  Ohne
  Secrets bleibt alles wie bisher.
- Dieselbe Datei liegt in cosmos, kontor und ufo (`.github/ci/setup-aiml.sh`).

## 112.7 Abnahme (`deploy/server/test_install.sh`, CI-Job `server-setup`)

Ein frischer GitHub-Runner (Ubuntu 24.04, mit systemd und AppArmor) spielt den Server:

1. baut `cosmosd`, `cosmos-api`, `agent`; startet einen **kontor-Ersatz**
   (`test/kontor_stub.py`, das generische Repository mit Bearer-Prüfung — das echte kontor ist
   ein privates Repository und für diesen Job nicht ladbar); legt vorher eine eigene Pipeline
   `blob_probe.yaml` und die Überbleibsel einer früheren Fassung (`aiml_to_kontor.yaml`,
   `aiml-mirror`, `aiml.env`) auf den Rechner;
2. `install.sh` mit Zugängen aus Dateien;
3. prüft: drei Dienste aktiv; cosmosd und Gateway horchen **nur** auf 127.0.0.1; der Agent steht
   in `/api/v1/cluster`; die Überbleibsel sind weg (F112-16), `cat-aiml_to_kontor` steht
   **nicht** im Katalog, `cat-blob_probe` schon (`from_dir`);
4. startet `cat-blob_probe`, wartet auf `done`: ein Schritt legt mit `kontor-blob put` eine Datei
   in kontor, liest sie mit `get` zurück und findet sie mit `has`; im kontor-Ersatz liegt sie mit
   der richtigen Prüfsumme;
5. `setup-aiml.sh` mit `AIML_KONTOR_URL` (und `AIML_KONTOR_STRICT=1`) baut eine venv **aus
   kontor** (die Ablage, wie aiml sie füllt, gebaut aus der venv dieses Laufs); ein unbekannter
   Schlüssel scheitert unter STRICT; ist kontor aus, fällt es mit Warnung auf GitHub zurück;
6. das Agent-Token steht in keiner Schritt-Ausgabe; ein Schritt kann `/etc/cosmos/api.token`
   und `/var/lib/cosmos` **nicht** lesen;
7. `install.sh` ein zweites Mal: Tokens unverändert, die eigene Pipeline steht noch, Dienste
   wieder aktiv, `cat-blob_probe` läuft wieder durch (idempotent).

**Grenze, nicht verschwiegen:** der Runner ist hier Prüfstand eines Installers, kein
Bau-Agent; gebaut wird auf dem Runner nichts mit cosmos.

## 112.8 Was der Betreiber tun muss (und warum nicht wir)

- auf dem Server: Checkout, `aiml build`, `sudo deploy/server/install.sh` — der Server ist von
  hier nicht erreichbar;
- in kontor: ein Token mit Rolle `writer@generic/cosmos` für **cosmosd** anlegen (nicht für den
  Agenten): damit fragt cosmosd die Lauf-Zertifikate an (§112.10);
- bei GitHub: in cosmos, kontor und ufo die Secrets `KONTOR_URL`, `KONTOR_CA` und ein Lese-Token
  (§112.6).

## 112.10 Kurzlebige Upload-Zertifikate statt eines Tokens auf dem Agenten

**Auftrag (User, 2026-12-09):** *„die zertifikat variante bitte"* — den pauschalen kontor-Token
der Agenten abschaffen; pro Lauf ein kurzlebiges Client-Zertifikat für mTLS.  Die ausstellende
CA hält **kontor** (entschieden 2026-12-09).

### Warum ein Zertifikat und nicht ein kurzlebiges Token

- **F112-17: Das Geheimnis verlässt den Agenten nicht.**  Der Agent erzeugt den privaten
  Schlüssel selbst und schickt nur einen CSR.  cosmosd, kontor, Protokolle und Leitungen sehen
  nie etwas, womit man sich ausweisen könnte.  Ein Token entsteht beim Aussteller, reist über
  den Agenten und geht mit jeder Anfrage mit; jede dieser Stellen kann es verlieren.
- **F112-18: Ein mitgelesenes Zertifikat ist wertlos.**  Es ist öffentlich; ohne den Schlüssel,
  der den TLS-Handshake signiert, öffnet es nichts.  Ein Bearer-Token öffnet für jeden, der es
  einmal gesehen hat.
- **F112-19: Der Ablauf hängt nicht an kontors Datenbank.**  `notAfter` ist signiert und wird
  im Handshake geprüft; kein Fehler in der Token-Verwaltung, kein zurückgespieltes Backup
  verlängert es.  Die Sperrliste (F112-24) muss nur die Minuten bis dahin halten.
- **F112-20: Der Bereich steht im Zertifikat.**  `URI:kontor:run-cert?scope=<prefix>` ist
  signiert und lässt sich nachträglich nicht ausweiten.

Der Preis: eine ausstellende CA in kontor und drei Bausteine im aiml-Laufzeitsystem
(aiml spec/67 §4a `x509.*`, spec/32_2 §3.11 `srv.request_client_cert`, `req.peer_cert`; aiml #81).
Bis dahin war mTLS in kontor nur eine Schranke im Handshake: der Handler sah das Zertifikat nicht,
und ohne Zertifikat kam niemand mehr hinein.

### Ablauf

```
agent ──claim_step {csr}──▶ cosmosd ──POST /api/v1/run-certs {csr, scope, ttl_s}──▶ kontor
      ◀─StepAssignment {secret kontor_cert: cert, ca}─┘   (Token aus /etc/cosmos/kontor-issuer.token)
agent: Schlüssel + Zertifikat nach <step>.secrets/ (0400) → Schritt: kontor-blob put … (mTLS)
report_step ──▶ cosmosd ──DELETE /api/v1/run-certs/<serial>──▶ kontor (gesperrt; läuft ohnehin ab)
```

1. **Schlüssel beim Agenten.**  Der Agent hält immer einen frischen P-256-Schlüssel samt CSR
   bereit (`x509.new_key`, `x509.csr`) und schickt den CSR mit jeder `claim_step`-Anfrage
   (`StepClaimReq.csr`).  Bekommt er eine Stufe, ist dieser Schlüssel verbraucht und er
   erzeugt den nächsten; bekommt er keine, bleibt er für die nächste Anfrage.  So braucht die
   Ausstellung keine eigene Runde, und der Schlüssel reist nie.
2. **Bindung wie jedes Geheimnis** (doc/spec/115).  Deklariert wird es unter `config.secrets`:

   ```yaml
   - secret: { name: kontor_upload, kind: kontor_cert, file: /etc/cosmos/kontor-issuer.token,
               scope: generic/cosmos, ca: /etc/cosmos/kontor-ca.pem }
   ```

   Eine Pipeline bindet es wie andere Geheimnisse (`secrets: [{ name: kontor_upload, env: KONTOR }]`),
   möglichst nur an der hochladenden Stufe (F115-7).  `file:`/`env:` ist das **Token von
   cosmosd** gegenüber kontor; es geht nie an den Agenten.  Die Adresse ist `config.kontor.url`.
3. **Ausstellen beim Zuteilen** (`claim_step`, F115-4).  cosmosd ruft
   `POST /api/v1/run-certs` mit dem CSR, dem Bereich `<scope>/<job>` und `ttl_s` = Frist der
   Stufe + 120 s (ohne Frist 3600 s).  kontor prüft, signiert, antwortet mit Zertifikat und
   Seriennummer.  Der Agent bekommt das Zertifikat und die kontor-CA, **kein** Token.
4. **Was der Schritt sieht** (Bindung `ENV`): `ENV_KEY`, `ENV_CERT`, `ENV_CA` (Pfade, 0400,
   neben dem Schrittverzeichnis, F115-11) und `ENV_SCOPE` (der Bereich).  `kontor-blob` nimmt
   sie (`KONTOR_CERT`, `KONTOR_KEY`, `KONTOR_SCOPE` — dieselben Namen wie die Bindung `KONTOR`).
5. **Ende.**  Mit `report_step` sperrt cosmosd die Seriennummer in kontor
   (`DELETE /api/v1/run-certs/<serial>`).  Geht das schief oder startet cosmosd neu, läuft das
   Zertifikat in Minuten von selbst ab.

### Regeln

- **F112-21: Die CA ist kontors und kurzlebig.**  kontor erzeugt sie beim ersten Bedarf unter
  `<data>/run-ca/` (`ca.key` 0600, `ca.crt`), 30 Tage gültig.  Beim Start erneuert kontor sie,
  wenn sie in weniger als 7 Tagen abläuft; die alte bleibt im Vertrauensbündel, bis ihr
  `notAfter` vorbei ist.  Ein Zertifikat lebt nie länger als seine CA (aiml spec/67 §4a.2).
- **F112-22: Ausgestellt wird nur, was der Anfragende selbst darf.**  `POST /api/v1/run-certs`
  verlangt das Recht `write` auf dem ganzen Bereich.  Ein Zertifikat kann also nie mehr als das
  Token von cosmosd; das Token für cosmosd bekommt darum nur `writer@generic/cosmos`
  (oder den Bereich seiner Pipelines), nicht `writer` und nie `admin`.  `ttl_s` höchstens
  `run_certs.max_ttl_s` (Vorgabe 3600, höchstens 86400).  Den Inhalt des Zertifikats bestimmt
  kontor, nicht der CSR (Subjekt `CN=run-cert`, SAN-URI mit dem Bereich, `clientAuth`).
- **F112-23: Ein Zertifikat darf lesen und hochladen, nur in seinem Bereich.**  kontor macht
  aus einem gültigen Lauf-Zertifikat den Aufrufer `cert:<serial>` mit den Rechten `read` und
  `write` auf `<scope>` — kein `delete`, kein `admin`, keine Tokens, keine Einstellungen.  Ein
  `Authorization`-Kopf in derselben Anfrage gewinnt (wie bisher).
- **F112-24: Gesperrt ist gesperrt.**  kontor merkt sich jede ausgestellte Seriennummer bis zu
  ihrem `notAfter` (`<data>/run-ca/issued.json`) und lässt nur diese gelten.  Ein Zertifikat
  der CA, das kontor nicht ausgestellt hat oder das gesperrt ist, ist kein Aufrufer (`401`).
  Sperren darf, wer `write` auf dem Bereich hat.
- **F112-25: mTLS ist freiwillig.**  kontor verlangt Zertifikate nicht von allen
  (`srv.request_client_cert`): Browser, GitHub-Runner und Tokens arbeiten wie bisher.  Wer
  ein Zertifikat zeigt, muss eines der Lauf-CA (oder von `tls.client_ca_file`) zeigen, sonst
  scheitert schon der Handshake.  Ohne `tls:` gibt es keine Lauf-Zertifikate (`409`).
- **F112-26: Kein Zugang mehr auf dem Agenten.**  `install.sh` legt `/etc/cosmos-agent/kontor.token`
  nicht mehr an und **löscht** ein vorhandenes (F112-16), statt es stehen zu lassen: es ist
  genau der Zugang, der weg soll.  `--kontor-token-file` heißt jetzt `--kontor-issuer-token-file`
  und landet in `/etc/cosmos/kontor-issuer.token` (root:cosmos 0640), dazu die Deklaration
  `kontor_upload` in `/etc/cosmos/cosmos.yaml`.

### Abnahme

- **A112-10** kontor `tests/run_certs.sh`: Ausstellen (nur mit `write` auf dem Bereich,
  `ttl_s` begrenzt, CSR mit falscher Signatur abgelehnt), Upload mit dem Zertifikat im Bereich
  `201`, außerhalb `403`, `DELETE` `403`, nach Sperre `401`, ohne Zertifikat und ohne Token wie
  bisher, fremde CA scheitert im Handshake, Neustart behält Sperren und CA.
- **A112-11** cosmos `test/test_step_secrets.aiml`: `kontor_cert` bindet ohne Token beim Agenten;
  der Agent schreibt Schlüssel, Zertifikat, CA; ohne CSR (älterer Agent) endet die Stufe mit 125.
- **A112-12** `deploy/server/test_install.sh`: `cat-blob_probe` lädt mit dem Lauf-Zertifikat
  hoch; `/etc/cosmos-agent/kontor.token` gibt es nicht mehr; ein Schritt kann
  `/etc/cosmos/kontor-issuer.token` nicht lesen.

## 112.9 Offen

- **Quellbau von aiml in cosmos**: braucht exodus, 171 festgelegte apt-Pakete und LLVM — auf 2–4
  Kernen eine Stunde, und `apt-get download` findet im Sandkasten keine Paketlisten.  Ein eigener
  Bau-Weg für apt im Sandkasten oder ein Basis-Abbild mit Container-Agent wäre nötig.
- **Weitere Blobs**: dieselbe Form (`kontor-blob put`) trägt auch Bauergebnisse von kontor, ufo
  und cosmos; dafür braucht es nur Dateien in `/etc/cosmos/pipelines/`.
