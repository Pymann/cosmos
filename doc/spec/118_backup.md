# 118 — Sicherung von kontor und cosmos

Status: **Entwurf zur Abstimmung**, 2026-12-09.  Noch nichts davon ist gebaut.  Die Fragen,
die vor dem Bau entschieden sein müssen, stehen in §118.6.

**Auftrag (User, 2026-12-09):** *„dann spezifizieren wir kontor und cosmos backups"* — Anlass ist
die Einsatzbewertung vom selben Tag: Sicherungen laufen nicht automatisch, für kontor gibt es nur
ein händisches `backup_data.sh`, für cosmos gar nichts, und alles liegt auf einem Server.

---

## 118.0 Befunde, bevor entworfen wird

**F118-1: kontor hat eine Sicherung, die niemand anstößt.**  `backup_data.sh` (kontor) zieht
`data/` per `rsync` auf den Rechner, von dem es gestartet wird, prüft danach Dateizahl und Bytes
und behält beliebig viele Stände (über zehn meldet es nur).  Es läuft nur von Hand, die Kopie ist
**unverschlüsselt** und enthält damit `data/licensing/signing.key` (fälscht jede Lizenz),
`auth/` (Konten, Token-Hashes) und `hooks/subs/` (Webhook-Secrets im Klartext).  Ein Zeitpunkt
ist die Kopie nur mit `--stop-service`, das den Dienst für die **ganze** Übertragung anhält.

**F118-2: cosmos hat keine.**  Verloren ginge `/var/lib/cosmos/` (die AionDB von cosmosd: Jobs,
Läufe, Nummern, Konten, Freigaben, Parameter, die Spur aus doc/spec/91 §AP2.E.1, Lauf-Protokolle)
und `/etc/cosmos/` (Erklärung, Pipelines des Katalogs, Admin-Zugang, API-Token).  Der Agent
(`/var/lib/cosmos-agent/`) lässt sich neu einrichten (doc/spec/112 `install.sh`), seine Schritt-
verzeichnisse sind Arbeitsplätze und keine Daten.

**F118-3: Eine Kopie auf derselben Platte ist keine Sicherung.**  kontor, cosmos und 9rooms
teilen einen Server (OVH, 2 vCPU, 3,7 GB RAM, 38 GB Platte, rund 32 GB frei, kontor
`OPERATIONS.md`).  Gegen Bedienfehler hilft eine Kopie dort, gegen den Verlust der Maschine nicht.

**F118-4: Die beiden Datenarten brauchen verschiedene Wege zum Zeitpunkt.**
- kontor schreibt **nur ganze Dateien** über Temp-Datei und `rename` (kontor README „Storage");
  Blobs unter `cas/` sind unveränderlich.  Ein Baum aus **harten Links** (`cp -al`) friert diesen
  Stand darum ein: wer danach schreibt, ersetzt die Datei, statt sie zu ändern, und der Link zeigt
  weiter auf die alte.  Das dauert bei kleinen Dateien Sekunden, nicht Minuten.
- cosmosd hält seine KVs als **mmap-te WAL-Dateien**, die an Ort und Stelle wachsen (aiml
  spec/31 §6.2).  Ein harter Link friert sie nicht ein.  Eine laufende Kopie ist ein
  Absturzabbild, das die WAL wohl lesbar macht, aber die KVs untereinander nicht zu einem
  Zeitpunkt.  Die Dateien sind dünn besetzt (16 MB scheinbar je KV), also nur mit
  `cp --sparse=always`/`rsync -S` kopieren (spec/31 §6.8).

**F118-5: Jede aiml-Aktualisierung kann die Daten unlesbar machen.**  Ein neues Feld an einem
gespeicherten Modell ändert den Schema-Fingerabdruck (doc/spec/108 F108-2), ein neues
WAL-Format wird mit FATAL abgelehnt (spec/31 §6.8, „`rm -rf aiondb/`").  Der wichtigste
Sicherungszeitpunkt ist darum **unmittelbar vor jeder Auslieferung**, nicht nur nachts.

**F118-6: Nicht alles muss mit.**  cosmos' Schritt-Cache (CAS, ActionCache, doc/spec/96) ist
wiederherstellbar, indem man neu baut; `data/tmp/` von kontor ist Spool laufender Anfragen.
Beide bleiben draußen.  Wie groß `data/` von kontor heute ist, ist von hier aus nicht messbar;
das ist die erste Zahl, die der Bau braucht (§118.6, Frage 1).

---

## 118.1 Ziele

| | Vorschlag | warum |
|---|---|---|
| **RPO** (höchstens verlorene Zeit) | 24 h, dazu ein Stand vor jeder Auslieferung | Veröffentlichungen kommen aus CI-Läufen und lassen sich wiederholen; Konten und Jobs ändern sich selten |
| **RTO** (bis wieder in Betrieb) | ein halber Tag, auf einer frischen Maschine | ein Betreiber, kein Bereitschaftsdienst |
| **Ort** | außerhalb des Servers und außerhalb von OVH-Region und Platte | F118-3 |
| **Schutz** | verschlüsselt, bevor es den Server verlässt | F118-1: Signierschlüssel, Token, Secrets |
| **Nachweis** | eine Wiederherstellung wird regelmäßig **geprobt**, nicht nur die Sicherung | eine ungeprüfte Sicherung ist eine Hoffnung (so steht es schon in `backup_data.sh`) |

---

## 118.2 Entwurf

### 118.2.1 Werkzeug: restic

- **F118-7: restic statt eigenem Skript.**  Verschlüsselt auf dem Server (AES-256, Schlüssel aus
  einem Passwort), dedupliziert über alle Stände, überträgt nur Neues, prüft sich selbst
  (`restic check`) und kann SFTP, S3 und OVH Object Storage als Ziel.  Es ist ein einzelnes
  Programm aus Ubuntu (`apt install restic`).  Ein eigenes `rsync`-Skript müsste Verschlüsselung,
  Aufbewahrung und Prüfung nachbauen.  borg könnte dasselbe, braucht aber auf der Gegenseite
  ebenfalls borg; restic kommt mit jedem S3- oder SFTP-Speicher aus.
- **Ein Repository für beide Dienste**, getrennt durch Tags (`kontor`, `cosmos`).  Die
  Deduplizierung wirkt dann auch zwischen kontor-Blobs und cosmos-Dateien, und es gibt nur ein
  Passwort zu verwahren.

### 118.2.2 Der Zeitpunkt (F118-4)

Ein Lauf hält jeden Dienst nur so kurz an, wie das Einfrieren dauert, und überträgt danach aus
dem eingefrorenen Stand:

```
1. systemctl stop kontor
   cp -al /home/ubuntu/kontor/data  /var/backups/stage/kontor     # harte Links, Sekunden
   systemctl start kontor
2. systemctl stop cosmos-api cosmosd                                # der Agent verbindet sich neu
   cp -a --sparse=always /var/lib/cosmos /var/backups/stage/cosmos  # echte Kopie, KV klein
   cp -a /etc/cosmos                     /var/backups/stage/cosmos-etc
   systemctl start cosmosd cosmos-api
3. restic backup /var/backups/stage --tag nightly --exclude 'kontor/tmp' --exclude <cosmos-CAS>
4. rm -r /var/backups/stage
```

- **F118-8: Die Haltezeit wird gemessen und protokolliert**, je Dienst.  Wird sie größer als
  30 s, ist das ein Befund (der Baum ist zu groß für `cp -al`, oder die KVs von cosmos sind
  gewachsen), keine stille Verschlechterung.
- **F118-9: Platz.**  Die Bühne von kontor kostet nur Verzeichniseinträge (harte Links), die von
  cosmos die echte Größe der KVs.  Vor Schritt 1 wird geprüft, dass doppelt so viel frei ist wie
  `/var/lib/cosmos` belegt; sonst bricht der Lauf ab, **bevor** ein Dienst angehalten wird.

### 118.2.3 Wann

- **Nachts per systemd-Timer** (`backup.timer`, 03:30 Serverzeit, `Persistent=true`, damit ein
  verpasster Lauf nach dem Start nachgeholt wird).  Kein Cron, kein cosmos-Job: ein cosmos-
  Schritt darf `/var/lib/cosmos` gerade **nicht** lesen (doc/spec/112 F112-6).
- **Vor jeder Auslieferung** (F118-5): `deploy.sh` (kontor) und `install.sh` (cosmos) starten
  `backup.service` und warten auf sein Ende; scheitert es, liefern sie **nicht** aus, außer mit
  `--no-backup`.  Diese Stände tragen das Tag `pre-deploy` und den Versionsstand.

### 118.2.4 Aufbewahrung

`restic forget --keep-daily 7 --keep-weekly 5 --keep-monthly 12 --tag nightly` nach jedem Lauf,
`restic prune` sonntags.  `pre-deploy`-Stände: die letzten 10.  Gelöscht wird **nur** durch diese
Regel, nie von Hand im Ziel.

### 118.2.5 Geheimnisse

- `/etc/backup/restic.env` (root, 0600): Ziel, Zugang zum Ziel, `RESTIC_PASSWORD_FILE`.
- `/etc/backup/restic.password` (root, 0600).  **Dieses Passwort muss zusätzlich außerhalb des
  Servers verwahrt werden** (Passwortmanager, Papier).  Geht der Server verloren und mit ihm das
  einzige Passwort, ist jede Sicherung wertlos.
- Der Zugang zum Ziel darf **schreiben, aber nicht löschen**, wo das Ziel das kann (S3: eigener
  Schlüssel ohne `DeleteObject`, Aufbewahrung über Object Lock).  Wer den Server übernimmt, kann
  dann die Sicherungen nicht mitlöschen.  `forget`/`prune` laufen dann mit einem zweiten Zugang
  von außen (Frage 4).
- Damit liegt der Lizenz-Signierschlüssel nur noch verschlüsselt außerhalb.  Ob
  `backup_data.sh` die unverschlüsselte Kopie auf dem Rechner des Betreibers weiter anlegen soll,
  ist Frage 6.

### 118.2.6 Überwachung

- Jeder erfolgreiche Lauf schreibt `/var/lib/backup/last_ok` (Zeit, Snapshot-ID, Haltezeiten,
  übertragene Bytes).  `deploy.sh --verify` (kontor) und `cosmosctl status` melden, wenn der
  letzte gute Lauf **älter als 36 h** ist.
- Ein gescheiterter Lauf (`OnFailure=`) braucht einen Weg nach außen.  Der Server verschickt
  heute keine Mail; Frage 5.

### 118.2.7 Wiederherstellung und Probe

- **Anleitung** in `deploy/server/RESTORE.md` (cosmos) und `OPERATIONS.md` (kontor): frische
  Maschine, `install.sh`/`deploy.sh` ohne Daten, `restic restore <snapshot> --target /`, Dienste
  starten, prüfen.
- **F118-10: Die Probe ist automatisch.**  Monatlich (`backup-drill.timer`) stellt der Server den
  neuesten Stand nach `/var/backups/drill/` wieder her, startet kontor und cosmosd daraus auf
  Ersatzports (127.0.0.1) und prüft: kontor `health`, ein bekannter Download mit Prüfsumme, die
  Zahl der Konten; cosmosd liest alle Läufe ohne unlesbare Datensätze (`check_schema`,
  doc/spec/102 F102-8), die Jobs sind da.  Danach wird alles entfernt.  Ergebnis in
  `/var/lib/backup/last_drill`, gleiche 36-h-Logik mit 35 Tagen.
  Platzbedarf: einmal die echte Größe der Daten; reicht der Platz nicht, sagt die Probe das und
  stellt nur cosmos und eine Stichprobe von kontor wieder her.
- `restic check --read-data-subset=5%` wöchentlich: liest einen Teil der Daten im Ziel wirklich.

---

## 118.3 Was gebaut wird (wenn §118.6 entschieden ist)

| Stück | Ort |
|---|---|
| `backup.sh` (Bühne, restic, Aufbewahrung, `last_ok`) | `deploy/server/backup/` in cosmos, weil cosmos dort schon die Server-Einrichtung hält (doc/spec/112); kontor bekommt einen Verweis |
| `backup.service`, `backup.timer`, `backup-drill.service`, `backup-drill.timer` | ebenda, `systemd/` |
| Einrichtung: `restic` installieren, `/etc/backup/` anlegen, `restic init` | `install.sh --with-backup` |
| Sicherung vor Auslieferung | kontor `deploy.sh`, cosmos `install.sh` |
| Prüfung des Alters | kontor `deploy.sh --verify`, `cosmosctl status` |
| Test | `test_install.sh` (doc/spec/112 §112.7): Sicherung gegen ein lokales restic-Repository, Wiederherstellung auf Ersatzports, beide Dienste lesen ihre Daten |

---

## 118.4 Was nicht dazugehört

- **9rooms.**  Läuft auf derselben Maschine und hat eigene Daten (`aiondb/`), aber dieses Kapitel
  bezieht sie nicht ein, solange nicht entschieden ist (Frage 7).
- **Hochverfügbarkeit.**  Eine Sicherung bringt den Dienst nach einem Verlust zurück; sie hält ihn
  nicht am Laufen.  Das ist doc/spec/102.
- **Agenten auf anderen Rechnern.**  Sie tragen keine Daten, die cosmosd nicht auch hat.

---

## 118.5 Kosten

Bei der heutigen Größe (kontor im einstelligen GB-Bereich angenommen, cosmos darunter) kostet
ein externes Ziel wenige Euro im Monat: OVH Object Storage rund 0,01 €/GB, eine Hetzner Storage
Box (1 TB) rund 4 €.  Die nächtliche Haltezeit liegt geschätzt bei Sekunden je Dienst; F118-8
misst sie.

---

## 118.6 Offene Fragen (vor dem Bau zu entscheiden)

1. **Größe.**  Wie groß sind `~/kontor/data` und `/var/lib/cosmos` heute (`sudo du -sh` auf dem
   Server)?  Davon hängen Ziel, Kosten und die Probe (F118-10) ab.
2. **Ziel.**  OVH Object Storage in einer anderen Region (gleicher Anbieter, ein Vertrag), eine
   Hetzner Storage Box (anderer Anbieter, SFTP), oder beides?  Vorschlag: Storage Box, weil ein
   anderer Anbieter auch gegen Konto- oder Anbieterprobleme schützt.
3. **RPO.**  Reicht nachts plus vor jeder Auslieferung, oder soll kontor öfter (z. B. alle 6 h)?
4. **Nicht löschbar.**  Soll der Server-Zugang nur schreiben dürfen (Schutz gegen Übernahme), mit
   Aufräumen von außen, oder darf der Server selbst aufräumen (einfacher)?
5. **Alarm.**  Wohin meldet ein gescheiterter Lauf: Mail (dann braucht der Server einen
   Mailweg), ein Ping an einen Dienst wie healthchecks.io, oder ein Eintrag, den cosmos und
   kontor in ihrer Oberfläche zeigen?
6. **`backup_data.sh`.**  Behalten als zweite, unverschlüsselte Kopie bei dir, verschlüsseln
   (`--encrypt` mit age/gpg), oder ablösen?
7. **9rooms.**  Mitsichern mit demselben Mechanismus?
8. **Haltezeit.**  Sind einige Sekunden Stillstand von kontor und cosmosd pro Nacht in Ordnung?
   Die Alternative ohne Stillstand wäre ein Dateisystem-Schnappschuss (LVM/btrfs), den der
   Server heute nicht hat.
