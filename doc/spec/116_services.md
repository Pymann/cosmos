# 116 — Dienste: was dauerhaft läuft

Status: Entwurf, erste Ausbaustufe umgesetzt (§116.9).  Bis hierher kannte cosmos nur Arbeit, die
**endet**: ein Schritt läuft, meldet einen Rückgabewert, fertig (`101`, `103`).  Ein **Dienst**
ist das Gegenteil — ein Prozess, der laufen *soll*, und dessen Ende ein Fehler ist, den der
Server behebt.  Das Vorbild ist ein Kubernetes-`Deployment`; übernommen wird die Absicht
(gewünschter Zustand, Nachführen, Neustart, Verteilung), nicht der Apparat.

## 116.1 Begriffe

- **Dienst** (`ServiceDef`): *was* laufen soll — Befehl, Umgebung (`image`), Etiketten, Anzahl
  der Kopien, Neustart-Regel.  Er ist der **gewünschte Zustand**.
- **Kopie** (`ServiceReplica`, Schlüssel `<dienst>/<n>`): *eine* laufende Instanz.  Sie ist der
  **beobachtete Zustand** und gehört dem Server, nicht dem Agenten.
- **Nachführen**: der Server vergleicht beides und gleicht an — neue Kopien anlegen, überzählige
  stoppen, ausgefallene neu vergeben.

- **F116-1** Ein Dienst ist **kein Schritt mit langer Zeitgrenze**.  Ein Schritt, der endet, ist
  fertig; eine Kopie, die endet, ist **ausgefallen**.  Darum eigene Datensätze und eine eigene
  Zuteilung (`claim_service`), nicht ein Feld mehr an `PipelineStage` — ein Feld mehr hätte
  zudem jeden gespeicherten Lauf unlesbar gemacht (`108` F108-2).
- **F116-2** Ein Agent, der Dienste fährt, nimmt **weiter Schritte**.  Ein Dienst belegt einen
  **Dienst-Platz** des Agenten (`--service-slots`, Vorgabe 4), nicht seinen einen Schritt-Platz
  (`103` §103.8).  Sonst legte der erste Dienst jeden Build-Agenten still.

## 116.2 Der Dienst

```yaml
service:
  name:     web                         # [a-z0-9-], eindeutig, Teil jedes Kopie-Schlüssels
  command:  "python3 -m http.server 8080"
  image:    ""                          # wie bei Stufen (F110-73): "" = Dateisystem des Knotens
  labels:   "linux,x86_64"              # ALLE müssen passen; die Agent-Kennung zählt als Etikett
  replicas: 2
  restart:  always                      # always | on-failure | never
  spread:   agent                       # agent = höchstens eine Kopie je Agent | none
```

- **F116-3** `labels` ist eine **Und-Liste**: jede genannte Marke muss der Agent führen
  (`label_ok` aus `101`, je Eintrag).  Ein Dienst „nur auf diesem Rechner" nennt die Kennung
  des Agenten (F103-3, wie bei Stufen).
- **F116-4** Ein Dienst wird **als Ganzes** gesetzt (`apply_service`).  Ändert sich, *was*
  läuft (`command`, `image`, `labels`) oder was mit der Zuteilung reist (`health`, `port`,
  §116.10, §116.12), steigt seine **Generation**; ebenso, wenn ein gelöschter Dienst unter
  demselben Namen neu gesetzt wird.  Jede Kopie einer älteren Generation wird ersetzt
  (§116.11).  Eine reine Änderung von `replicas`, `restart`, `spread`, `health_every_s`,
  `health_fails`, `health_grace_s` oder `max_unavailable` lässt laufende Kopien in Ruhe.
- **F116-4a** Grenzen, geprüft beim Setzen (sonst Ablehnung mit Grund, REST 400): `name` 1–40
  Zeichen aus `a-z0-9-`; `replicas` 0–100; `command` nicht leer, sobald `replicas > 0`;
  `restart` ∈ `always`, `on-failure`, `never` (leer = `always`); `spread` ∈ `agent`, `none`
  (leer = `agent`); `port` 0–65535; `health_every_s` 1–3600; `health_fails` 1–100;
  `health_grace_s` 0–3600; `max_unavailable` ≥ 1.  Leere Zahlenfelder bekommen die Vorgaben aus
  §116.10/§116.11 und werden **ausdrücklich gespeichert**.
- **F116-4b** Jede Kopie (und ihre Gesundheitsprüfung) bekommt in ihrer Umgebung
  `COSMOS_SERVICE` (Dienstname), `COSMOS_REPLICA` (Schlüssel `<dienst>/<n>`), `COSMOS_AGENT`
  (Agent-Kennung) und, bei `port > 0`, `COSMOS_PORT` (F116-28).  Sie läuft im Sandkasten des
  Agenten wie ein Schritt (oder direkt mit `--in-container 1`), Arbeitsverzeichnis und Ausgabe
  unter `<work-root>/services/<key>/`.

## 116.3 Zuteilung — gezogen, wie Schritte

Der Agent fragt (`101` F101-1), der Server entscheidet.

```
claim_service:  { agent_id, labels, image, free_slots }  ->  { found, key, service, command, image, attempt, lease_until, generation }
```

- **F116-5** Zuteilbar ist eine Kopie im Zustand `pending`, deren Wartefrist (`not_before`,
  §116.5) verstrichen ist, deren Etiketten und Umgebung passen — und, bei `spread: agent`,
  wenn der fragende Agent **keine andere lebende Kopie desselben Dienstes** hält.  So verteilt
  sich ein Dienst mit zwei Kopien auf zwei Agenten, sobald es zwei passende gibt, und
  **wartet** sonst, statt beide auf denselben Rechner zu legen.
- **F116-6** Die Reihenfolge ist fest: der Schlüssel `<dienst>/<n>`, als Text sortiert.  Wer zuerst fragt,
  bekommt die erste passende — das ist bei Diensten harmlos, weil `spread` die Verteilung
  erzwingt und nicht die Fragereihenfolge.
- **F116-7** `free_slots == 0` heißt: nichts geben.  Der Agent weiß, wie viele Dienste er
  verträgt; der Server zählt nicht nach (F101-2: Fähigkeiten, kein Wunsch).

## 116.4 Lehen, Lebenszeichen, Stopp

Eine zugeteilte Kopie ist ein Lehen wie ein Schritt (`101` §101.2): Frist 30 s, der Agent
erneuert alle 10 s (`renew_service`).

```
renew_service:  { agent_id, key, attempt }  ->  { keep }      # 1 = weiterlaufen, 0 = stoppen
```

- **F116-8** Die Antwort auf das Lebenszeichen trägt den **Stopp-Befehl**.  `keep = 0` heißt:
  diese Kopie soll nicht mehr laufen — weil der Dienst verkleinert, gelöscht oder in einer
  neuen Generation gesetzt wurde, oder weil das Lehen abgelaufen und die Kopie schon anderswo
  vergeben ist (Versuchsnummer passt nicht, `101` F101-7).  Der Server schiebt nichts; der
  Agent erfährt es beim nächsten Takt, spätestens nach 10 s.
- **F116-9** Gestoppt wird **freundlich, dann hart**: `SIGTERM` an die Prozessgruppe, nach 10 s
  `SIGKILL` (aiml spec/23 §5.2 `signal`/`kill`).  Danach meldet der Agent das Ende wie jedes
  andere (`report_service`).
- **F116-10** Läuft ein Lehen ab, ist der **Agent verloren**, nicht der Dienst: die Kopie geht
  sofort zurück auf `pending` — **ohne** Wartefrist, denn der Fehler lag beim Knoten, nicht beim
  Befehl — und wird beim nächsten passenden Agenten neu gestartet.  Das ist die Verteilung bei
  Ausfall.  Kommt der alte Agent zurück, sagt ihm `renew_service` `keep = 0` (F116-8); zwei
  Kopien laufen also höchstens bis zum nächsten Lebenszeichen gleichzeitig.
- **F116-11** Ein Agent-**Neustart** ist kein Ausfall: die Kopie läuft abgekoppelt weiter (aiml
  spec/23 §5.4), der Agent nimmt sie aus seiner Ablage wieder auf und erneuert weiter.  Erst
  wenn sein Neustart länger als die Frist dauert, gilt F116-10.

## 116.5 Ende einer Kopie, Neustart

```
report_service: { agent_id, key, attempt, exit_code, output }  ->  { accepted, reason }
```

| `restart`    | Rückgabewert 0        | Rückgabewert ≠ 0      |
|--------------|-----------------------|-----------------------|
| `always`     | neu starten           | neu starten           |
| `on-failure` | `done` (bleibt aus)   | neu starten           |
| `never`      | `done`                | `failed`              |

- **F116-12** „Neu starten" heißt: Zustand `backoff` mit Wartefrist, danach `pending`.  Die
  Frist wächst mit jedem Ausfall in Folge: 1 s, 2 s, 4 s … höchstens 5 min (wie Kubernetes'
  `CrashLoopBackOff`).  Ohne sie hielte ein sofort abstürzender Befehl den Agenten in einer
  Dauerschleife, die das Protokoll füllt.
- **F116-13** Eine Kopie, die **mindestens 10 min** lief, bevor sie endete, beginnt wieder bei
  1 s: sie ist nicht kaputt, sie ist einmal umgefallen.
- **F116-14** Ein Ende, das der Server **bestellt** hat (F116-8: verkleinert, gelöscht, neue
  Generation), ist kein Ausfall: kein Neustart-Zähler, keine Wartefrist.  Die Kopie wird
  entfernt (verkleinert/gelöscht) oder sofort `pending` (neue Generation).
- **F116-15** Ein Bericht mit falscher Versuchsnummer oder von einem Agenten, dem die Kopie
  nicht gehört, wird **verworfen** (`101` F101-7) — sein Ergebnis gehört nicht mehr ihm.

## 116.6 Nachführen: skalieren, ändern, löschen

- **F116-16** `apply_service` legt fehlende Kopien `0 … replicas-1` als `pending` an und
  markiert Kopien mit Nummer `≥ replicas` als `stopping`.  Eine `stopping`-Kopie ohne Agent
  (`pending`, `backoff`) wird sofort entfernt; eine laufende bekommt `keep = 0` und wird
  entfernt, sobald ihr Ende gemeldet ist oder ihr Lehen abläuft.
- **F116-17** Eine neue Generation (F116-4) stoppt laufende Kopien nicht alle zugleich, sondern
  rollend (§116.11).
- **F116-18** `delete_service` setzt `replicas = 0` und `deleted = 1`.  Der Dienst-Datensatz
  verschwindet, sobald keine Kopie mehr lebt.

## 116.7 Zustände einer Kopie

```
          claim                 exit / Regel sagt neu       Frist um
pending ────────► running ──────────────────────► backoff ───────────► pending
   ▲                │  │                                    
   │  Lehen abgel.  │  │ exit / Regel sagt aus              
   └────────────────┘  └──────────────────────► done | failed
         (F116-10)

stopping: bestellt beendet (F116-14) — wird entfernt oder (neue Generation) wieder pending
```

## 116.8 Sichtbarkeit

- **F116-19** Jeder Dienst erscheint im Cluster-Schnappschuss als `Workload` (das Modell gab es
  schon, `shared/workload.aiml`): `kind = service`, `desired_replicas`, `ready_replicas` (= Kopien
  in `running`), `assigned_node_ids` (= Agenten der laufenden Kopien), `status` (`running`,
  `degraded`, `pending`, `stopped`).  Seit §116.10 zählt als bereit nur, wer läuft **und** bereit
  gemeldet ist.  Die Cluster-Seite zeigt Workloads bereits.  Die erfundenen
  Demo-Workloads verschwinden damit nicht — sie entstehen nur mit `COSMOS_SEED_DEMO=1`.
- **F116-20** Bedienung über RPC: `apply_service` (`{token, service}`), `delete_service`,
  `list_services` (→ `{services: [ServiceDef], replicas: [ServiceReplica]}`).  REST (`111`
  §111.8): `GET /services`, `PUT /services/:name` (Körper wie `ServiceDef` ohne `name`; der Name
  kommt aus dem Pfad), `DELETE /services/:name`; `cosmosctl services`.

## 116.9 Erste Ausbaustufe — Stand

Umgesetzt (`sources/server/service_control.aiml`, `service_handlers.aiml`,
`sources/agent/agent_service.aiml`, `agent_svc_proxies.aiml`, `sources/proxy/svc_proxy.aiml`)
und geprüft:

- `test/test_service_control.aiml` (Logik, 58 Prüfungen, in `run_tests.sh`): Verteilung,
  Etiketten, Ablauf des Lehens mit Neuvergabe, Stopp für den zurückkehrenden Agenten, späte
  Berichte, Absturzschleife mit Wartefrist und Rücksetzen, `always`/`on-failure`/`never`,
  Verkleinern, Vergrößern, neue Generation, Löschen; Bereitschaft, Endpunkt-Tabelle, rollendes
  Update Schritt für Schritt (§116.10–§116.12).
- `run_e2e_services.sh` (echte Prozesse: ein Server, drei Agenten, im Sandkasten und direkt):
  zwei Kopien auf zwei Agenten, Absturzschleife, `kill -9` eines Agenten → Kopie läuft auf dem
  dritten weiter, der Agent kommt zurück und stoppt seine verwaiste Kopie, Verkleinern, Löschen;
  ein HTTP-Dienst hinter festem Port, Verteilung auf beide Kopien, eine kranke Kopie fällt aus
  dem Verkehr und wird nach drei Fehlschlägen neu gestartet, rollendes Update ohne eine einzige
  gescheiterte Anfrage.
- `run_e2e_api.sh`: `GET/PUT/DELETE /services`, Rollen-Tor (403), Namensprüfung (400).

Bedienung:

```
cosmosctl service-set web 2 python3 -m http.server '$COSMOS_PORT'
cosmosctl services
cosmosctl service-rm web
cosmosctl api PUT /services/web '{"command":"…","replicas":2,"port":8080,"health":"curl -fsS http://127.0.0.1:$COSMOS_PORT/"}'
```

Ein Agent fährt Dienste ab diesem Stand von selbst (`--service-slots 4`); `--service-slots 0`
schaltet sie für einen Agenten ab.  Ein älterer Server kennt `claim_service` nicht — der Agent
merkt das nach drei Fragen ohne Antwort und fragt dann nur noch einmal je Minute.

## 116.10 Gesundheit — lebt er, und ist er bereit?

```yaml
service:
  health:         "curl -fsS http://127.0.0.1:$COSMOS_PORT/health"   # "" = keine Prüfung
  health_every_s: 10        # Takt der Prüfung (Vorgabe 10)
  health_fails:   3         # so viele Fehlschläge in Folge = krank (Vorgabe 3)
  health_grace_s: 10        # erst nach dieser Zeit ab Start prüfen (Vorgabe 10)
```

- **F116-21** Die Prüfung ist ein **Befehl**, kein Protokoll: Rückgabewert 0 = gesund.  Er läuft
  auf dem Agenten der Kopie, in derselben Umgebung wie sie (Sandkasten, Umgebung, `COSMOS_PORT`),
  mit dem Takt als Zeitgrenze.  Ein HTTP-Prober wäre eine zweite Sprache neben `curl`.
- **F116-22** Eine Kopie ist **bereit** (`ready`), wenn ihre letzte Prüfung gelang — ohne
  Prüfung, sobald sie läuft.  Nur bereite Kopien zählen als verfügbar (`ready_replicas`,
  §116.8) und bekommen Verkehr (§116.12).  Das meldet der Agent mit jedem Lebenszeichen.
- **F116-23** `health_fails` Fehlschläge **in Folge** heißen krank: der Agent beendet die Kopie
  (SIGTERM, dann SIGKILL, F116-9) und meldet das Ende mit dem Grund `health check failed`.  Der
  Server behandelt es wie einen Absturz: Neustart-Regel und Wartefrist (§116.5).  Damit endet
  der Fall „hängt, bleibt aber `running`".
- **F116-24** Vor `health_grace_s` wird nicht geprüft: ein Dienst, der eine halbe Minute zum
  Hochfahren braucht, soll nicht in eine Neustartschleife fallen, bevor er je antworten konnte.

## 116.11 Rollendes Update

```yaml
service:
  max_unavailable: 1        # höchstens so viele Kopien zugleich nicht verfügbar (Vorgabe 1)
```

- **F116-25** Eine neue Generation (F116-4) ersetzt laufende Kopien **nach und nach**: eine alte,
  bereite Kopie wird nur gestoppt, solange `replicas − verfügbare < max_unavailable` gilt.
  Verfügbar ist, wer läuft und bereit ist (F116-22), gleich welcher Generation.  Eine alte Kopie,
  die ohnehin nicht bereit ist, wird sofort ersetzt — sie trägt nichts.  Das ersetzt F116-17.
- **F116-26** Der Server führt **im Takt** nach (alle 5 s, mit dem Ablauf der Lehen), nicht nur
  bei `apply`: die nächste alte Kopie geht erst, wenn die neue bereit gemeldet ist, und das
  erfährt er aus einem Lebenszeichen.
- **F116-27** Verkleinern und Löschen sind **kein** rollendes Update: überzählige Kopien gehen
  sofort (F116-16).

## 116.12 Feste Adresse

```yaml
service:
  port: 8080                # die feste Adresse: <jeder Agent>:8080   (0 = keine)
```

Wie ein Kubernetes-`Service` mit `kube-proxy`: der Dienst hat **einen** Port, und auf jedem
Agenten, der Dienste fährt, nimmt ein Weiterleiter dort Verbindungen an und reicht sie an eine
bereite Kopie weiter — gleich, auf welchem Rechner sie läuft.

- **F116-28** Jede Kopie bekommt vom Agenten einen **eigenen Port** (`COSMOS_PORT`, der erste freie
  im Bereich 20000–29999) und lauscht dort.  Den festen Port belegt nie eine Kopie, sondern nur der
  Weiterleiter — sonst könnten zwei Kopien auf einem Rechner nicht nebeneinander laufen.
- **F116-29** Der Agent meldet Port und Erreichbarkeit (`--advertise`, Vorgabe: `HOSTNAME`) mit
  der Zuteilung und dem Lebenszeichen.  Der Server führt daraus die **Endpunkt-Tabelle**: je
  Dienst mit `port` die bereiten Kopien als `host:port` (`service_endpoints`).
- **F116-30** Der Weiterleiter ist ein eigener Prozess (`cosmos-svcproxy --listen <port>
  --targets <datei>`, Programmpfad aus `--svc-proxy` des Agenten, Vorgabe
  `/opt/cosmos/cosmos-svcproxy`), abgekoppelt wie eine Kopie, einer je festem Port und Agent.
  Die Zieldatei ist `<work-root>/services/proxy/<port>.targets`, eine Zeile `host:port` je
  bereiter Kopie.  Nennt die Tabelle einen Port nicht mehr, beendet der Agent seinen
  Weiterleiter.  Der Agent holt die Tabelle alle 10 s, schreibt sie in
  eine Datei, die der Weiterleiter bei **jeder neuen Verbindung** liest (Rundlauf, bei
  Verbindungsfehler die nächste).  Eigene Kopien erreicht er über `127.0.0.1`.  Fällt eine Kopie
  aus, verschwindet sie mit dem nächsten Lebenszeichen aus der Tabelle.
- **F116-31** Ist der feste Port auf dem Rechner schon belegt (ein zweiter Agent auf demselben
  Rechner, ein fremder Dienst), endet der Weiterleiter mit 98; der Agent versucht es erst nach
  einer Minute wieder und sagt es einmal im Protokoll.  Der Dienst bleibt über die anderen
  Agenten erreichbar.
- **F116-32** Es gibt **keine** virtuelle IP und keinen DNS-Namen: die Adresse ist
  `<Rechner eines Agenten>:<port>`.  Wer einen Namen will, legt einen DNS-Eintrag auf die
  Agenten-Rechner.

## 116.13 Offen

- **Ressourcen**: CPU/RAM je Kopie und Bin-Packing (`research/07`).  Heute zählt nur
  `--service-slots`.
- **Ausgabe**: die Ausgabe einer Kopie bleibt auf dem Agenten (`<work-root>/services/<key>/`);
  sie wird noch nicht zum Server gepumpt wie bei Schritten (`103` §103.4e).
- **Deklarativ** im Konfigurationskatalog (`100`, `casc`): heute nur per RPC/REST.
- **UDP** und TLS-Beendigung im Weiterleiter: er reicht TCP-Bytes durch, sonst nichts.
