#!/usr/bin/env bash
# Isolated functional drill using an existing file-only restic restore.
# Never activates WireGuard, never publishes ports, and never uses the live Compose project.
set -Eeuo pipefail
umask 077

RESTORE_ROOT=${RESTORE_ROOT:-/srv/projectd-restore}
BACKUP_CONFIG=${BACKUP_CONFIG:-/etc/projectd/backup.env}
RESTORE_RESULT=${RESTORE_RESULT:-/root/projectd-evidence/restore-result.txt}
PROJECT=${COMPOSE_PROJECT_NAME:-projectd-restore-drill}
EXPECTED_LIVE_PROJECT=${EXPECTED_LIVE_PROJECT:-coil-projectd}

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ $RESTORE_ROOT == /srv/projectd-restore ]] || { echo "Refusing unexpected restore path: $RESTORE_ROOT" >&2; exit 2; }
[[ $PROJECT == projectd-restore-drill ]] || { echo "Refusing unexpected Compose project: $PROJECT" >&2; exit 2; }
[[ $PROJECT != "$EXPECTED_LIVE_PROJECT" ]] || { echo "Compose project collides with live stack." >&2; exit 2; }
[[ -d $RESTORE_ROOT && -r $BACKUP_CONFIG && -r $RESTORE_RESULT ]] || { echo "Missing restore data/config/result." >&2; exit 1; }
for tool in docker python3 curl date; do command -v "$tool" >/dev/null || { echo "$tool is required." >&2; exit 1; }; done

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
EVIDENCE_DIR=/root/projectd-evidence/functional-$STAMP
WORK=$(mktemp -d /var/tmp/projectd-functional.XXXXXX)
mkdir -p "$EVIDENCE_DIR"
chmod 700 "$EVIDENCE_DIR" "$WORK"
LOG=$EVIDENCE_DIR/functional-drill.log
exec > >(tee -a "$LOG") 2>&1

COMPOSE_READY=0
CLEANUP_RESTORE=0
RTO_SECONDS=
RESTORE_START=
ACTIVE_START_EPOCH=$(date +%s)
ACTIVE_START_ISO=$(date -Is)
FINAL_CHECK_ISO=

on_exit() {
  local STATUS=$?
  trap - EXIT
  set +e
  set +x
  echo "== Cleanup: isolated Compose project and restored secrets =="
  CLEANUP_STATUS=0
  if [[ $COMPOSE_READY -eq 1 ]]; then
    "${COMPOSE[@]}" down -v --remove-orphans || CLEANUP_STATUS=1
  fi
  if docker ps -aq --filter "label=com.docker.compose.project=$PROJECT" | read -r _; then
    echo "FAIL: isolated containers remain." >&2
    CLEANUP_STATUS=1
  fi
  if docker volume ls -q --filter "label=com.docker.compose.project=$PROJECT" | read -r _; then
    echo "FAIL: isolated volumes remain." >&2
    CLEANUP_STATUS=1
  fi
  # A preflight failure is not a completed drill: keep the root-only copy for diagnosis/retry.
  if [[ $CLEANUP_RESTORE -eq 1 ]]; then
    rm -rf -- "$RESTORE_ROOT" || CLEANUP_STATUS=1
    [[ ! -e $RESTORE_ROOT ]] || { echo "FAIL: restore directory remains." >&2; CLEANUP_STATUS=1; }
  fi
  rm -rf -- "$WORK" || CLEANUP_STATUS=1

  echo "== Live stack post-check =="
  if ! curl -fsS http://127.0.0.1:13000/api/health; then CLEANUP_STATUS=1; fi
  printf '\n'
  if ! systemctl is-active projectd-sim@mati projectd-sim@szczecin; then CLEANUP_STATUS=1; fi
  if [[ $CLEANUP_STATUS -ne 0 ]]; then STATUS=1; fi

  ACTIVE_END_EPOCH=$(date +%s)
  ACTIVE_END_ISO=$(date -Is)
  ACTIVE_SECONDS=$((ACTIVE_END_EPOCH - ACTIVE_START_EPOCH))
  if [[ $STATUS -eq 0 && -z $RTO_SECONDS ]]; then
    echo "FAIL: successful checks have no RTO result." >&2
    STATUS=1
  fi
  {
    printf 'FUNCTIONAL_STATUS=%s\n' "$([[ $STATUS -eq 0 ]] && echo PASS || echo FAIL)"
    printf 'RESTORE_START=%s\n' "$RESTORE_START"
    printf 'FINAL_CHECK=%s\n' "$FINAL_CHECK_ISO"
    printf 'RTO_FROM_RESTIC_START_SECONDS=%s\n' "$RTO_SECONDS"
    printf 'ACTIVE_DRILL_START=%s\n' "$ACTIVE_START_ISO"
    printf 'ACTIVE_DRILL_END=%s\n' "$ACTIVE_END_ISO"
    printf 'ACTIVE_DRILL_SECONDS=%s\n' "$ACTIVE_SECONDS"
    printf 'CLEANUP_STATUS=%s\n' "$([[ $CLEANUP_STATUS -eq 0 ]] && echo PASS || echo FAIL)"
    printf 'RESTORE_DIRECTORY_REMOVED=%s\n' "$([[ ! -e $RESTORE_ROOT ]] && echo yes || echo no)"
    printf 'COMPOSE_PROJECT=%s\n' "$PROJECT"
    printf 'PUBLISHED_PORTS=0\n'
    printf 'WIREGUARD_ACTIVATED=no\n'
  } > "$EVIDENCE_DIR/functional-result.txt"
  echo "FUNCTIONAL_RESULT=$([[ $STATUS -eq 0 ]] && echo PASS || echo FAIL) EVIDENCE=$EVIDENCE_DIR"
  exit "$STATUS"
}
trap on_exit EXIT

RESTORE_START=$(sed -n 's/^START=//p' "$RESTORE_RESULT" | head -n 1)
[[ -n $RESTORE_START ]] || { echo "Missing original restic START." >&2; exit 1; }
date -d "$RESTORE_START" +%s >/dev/null

echo "== Safety prechecks =="
stat -c 'Restore root before enforcement: %a %U:%G %n' "$RESTORE_ROOT"
chown root:root "$RESTORE_ROOT"
chmod 700 "$RESTORE_ROOT"
stat -c 'Restore root enforced: %a %U:%G %n' "$RESTORE_ROOT"
[[ $(stat -c '%a %U:%G' "$RESTORE_ROOT") == '700 root:root' ]] || { echo "Unsafe restore root permissions." >&2; exit 1; }
[[ -z $(docker ps -aq --filter "label=com.docker.compose.project=$PROJECT") ]] || { echo "Isolated project containers already exist." >&2; exit 1; }
[[ -z $(docker volume ls -q --filter "label=com.docker.compose.project=$PROJECT") ]] || { echo "Isolated project volumes already exist." >&2; exit 1; }
curl -fsS http://127.0.0.1:13000/api/health
printf '\n'
systemctl is-active projectd-sim@mati projectd-sim@szczecin

# Read only the trusted administrator backup layout; values are never logged.
set -a
source "$BACKUP_CONFIG"
set +a
TOKEN_VAR=${BACKUP_INFLUX_TOKEN_VAR:-INFLUX_TOKEN}
mapfile -t PROJECTS < <(find "$RESTORE_ROOT" -type d -name project -print)
[[ ${#PROJECTS[@]} -eq 1 ]] || { echo "Expected exactly one restored project directory." >&2; exit 1; }
PROJECT_SRC=${PROJECTS[0]}
SNAPSHOT_ROOT=$(dirname "$PROJECT_SRC")
[[ -d $SNAPSHOT_ROOT/influxdb && -d $SNAPSHOT_ROOT/grafana && -d $SNAPSHOT_ROOT/mosquitto-data ]] || {
  echo "Snapshot lacks required data directories." >&2; exit 1;
}

ENV_FILE=$SNAPSHOT_ROOT/extra${PROJECTD_ENV_FILE:-/missing}
COMPOSE_FILE=$SNAPSHOT_ROOT/extra${PROJECTD_COMPOSE_FILE:-/missing}
if [[ ! -r $ENV_FILE || ! -r $COMPOSE_FILE ]]; then
  ENV_FILE=$PROJECT_SRC/deployment/contabo/.env
  COMPOSE_FILE=$PROJECT_SRC/deployment/contabo/compose.yml
fi
[[ -r $ENV_FILE && -r $COMPOSE_FILE ]] || { echo "No restored Compose/env pair." >&2; exit 1; }
printf 'Using restored Compose project source: %s\n' "${COMPOSE_FILE#"$RESTORE_ROOT/"}"

set -a
source "$ENV_FILE"
set +a
INFLUX_ORG=${INFLUX_ORG:-coil}
TOKEN=${!TOKEN_VAR:-}
[[ -n $TOKEN ]] || TOKEN=${INFLUX_TOKEN:-}
[[ -n $TOKEN ]] || { echo "No Influx operator token in restored env." >&2; exit 1; }
# Production snapshot uses the older SZCZ_TEMP_PASSWORD name; newer deployments use MQTT_SZCZ_TEMP_01_PASSWORD.
SENSOR_PASSWORD=${MQTT_SZCZ_TEMP_01_PASSWORD:-${SZCZ_TEMP_PASSWORD:-}}
[[ -n $SENSOR_PASSWORD ]] || { echo "No test-sensor credential in restored env." >&2; exit 1; }
[[ -n ${MQTT_TELEGRAF_PASSWORD:-} ]] || { echo "No Telegraf credential in restored env." >&2; exit 1; }

SOURCE_PASSWD=$(dirname "$COMPOSE_FILE")/mosquitto/passwd
[[ -r $SOURCE_PASSWD ]] || { echo "No restored Mosquitto password file." >&2; exit 1; }
# Verify Mosquitto's own $6$/$7$ formats, not glibc crypt. The sanitized temporary env
# supports the legacy SZCZ_TEMP_PASSWORD alias without copying unrelated secrets.
DRILL_ENV=$WORK/drill-credentials.env
{
  printf 'MQTT_SZCZ_TEMP_01_PASSWORD=%s\n' "$SENSOR_PASSWORD"
  printf 'MQTT_TELEGRAF_PASSWORD=%s\n' "$MQTT_TELEGRAF_PASSWORD"
} > "$DRILL_ENV"
chmod 600 "$DRILL_ENV"
if ! python3 "$(dirname -- "${BASH_SOURCE[0]}")/check_mosquitto_passwd.py" \
  --passwd "$SOURCE_PASSWD" --env "$DRILL_ENV" \
  --account SZCZ-TEMP-01 --account telegraf | tee "$EVIDENCE_DIR/credential-consistency.txt"; then
  echo "FAIL: restored MQTT credentials do not match. No automatic realignment is allowed; fix the source and repeat." >&2
  exit 1
fi
rm -f "$DRILL_ENV"

# Mount a root-only copy, leaving the restored source untouched. No password is changed.
cp "$SOURCE_PASSWD" "$WORK/mosquitto-passwd"
chown 1883:1883 "$WORK/mosquitto-passwd"
chmod 640 "$WORK/mosquitto-passwd"
echo "PASS: restored MQTT credentials match; no realignment performed"

OVERRIDE=$WORK/no-ports.yml
cat > "$OVERRIDE" <<YAML
services:
  mosquitto:
    ports: !reset
    volumes:
      - $WORK/mosquitto-passwd:/mosquitto/config/passwd:ro
  grafana:
    ports: !reset
YAML
COMPOSE=(docker compose --project-name "$PROJECT" --env-file "$ENV_FILE" -f "$COMPOSE_FILE" -f "$OVERRIDE")

# Resolve to JSON without printing it: resolved Compose configuration contains secrets.
"${COMPOSE[@]}" config --format json > "$WORK/resolved.json"
python3 - "$WORK/resolved.json" "$PROJECT" "$WORK/mosquitto-passwd" <<'PY'
import json, sys
path, expected_project, passwd_source = sys.argv[1:]
data = json.load(open(path, encoding="utf-8"))
assert data.get("name") == expected_project, (data.get("name"), expected_project)
published = {name: service.get("ports") for name, service in data.get("services", {}).items() if service.get("ports")}
assert not published, f"Published ports forbidden: {published}"
mounts = [volume for volume in data["services"]["mosquitto"].get("volumes", []) if volume.get("target") == "/mosquitto/config/passwd"]
assert len(mounts) == 1 and mounts[0].get("source") == passwd_source, "Isolated passwd override is not exclusive"
print(f"PASS: Compose project={expected_project}; published ports=0; isolated passwd override=exclusive")
PY
rm -f "$WORK/resolved.json"
COMPOSE_READY=1
CLEANUP_RESTORE=1

echo "== Restore InfluxDB native backup =="
"${COMPOSE[@]}" up -d influxdb
for _ in $(seq 1 60); do
  if "${COMPOSE[@]}" exec -T influxdb influx ping >/dev/null 2>&1; then break; fi
  sleep 2
done
"${COMPOSE[@]}" exec -T influxdb influx ping
"${COMPOSE[@]}" exec -T influxdb rm -rf /tmp/projectd-influx-restore
"${COMPOSE[@]}" exec -T influxdb mkdir -p /tmp/projectd-influx-restore
"${COMPOSE[@]}" cp "$SNAPSHOT_ROOT/influxdb/." influxdb:/tmp/projectd-influx-restore/
"${COMPOSE[@]}" exec -T influxdb influx restore /tmp/projectd-influx-restore --full --token "$TOKEN"
"${COMPOSE[@]}" exec -T influxdb rm -rf /tmp/projectd-influx-restore

echo "== Restore Grafana and Mosquitto volumes =="
"${COMPOSE[@]}" run --rm --no-deps --user root \
  -v "$SNAPSHOT_ROOT/grafana:/restore:ro" --entrypoint sh grafana \
  -c 'rm -rf /var/lib/grafana/* && cp -a /restore/. /var/lib/grafana/ && chown -R 472:472 /var/lib/grafana'
"${COMPOSE[@]}" run --rm --no-deps --user root \
  -v "$SNAPSHOT_ROOT/mosquitto-data:/restore:ro" --entrypoint sh mosquitto \
  -c 'rm -rf /mosquitto/data/* && cp -a /restore/. /mosquitto/data/ && chown -R 1883:1883 /mosquitto/data'

echo "== Start isolated services (no WireGuard, no published ports) =="
"${COMPOSE[@]}" up -d mosquitto grafana telegraf
for _ in $(seq 1 60); do
  if "${COMPOSE[@]}" exec -T influxdb influx ping >/dev/null 2>&1 && \
     "${COMPOSE[@]}" exec -T grafana wget -q -O - http://localhost:3000/api/health >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
"${COMPOSE[@]}" exec -T influxdb influx ping
if ! "${COMPOSE[@]}" exec -T grafana wget -q -O - http://localhost:3000/api/health; then
  echo "Grafana health check failed; last isolated container logs follow." >&2
  "${COMPOSE[@]}" logs --no-color --tail=120 grafana >&2 || true
  exit 1
fi
printf '\n'
sleep 15

HISTORICAL_CSV=$EVIDENCE_DIR/historical-latest.csv
HISTORICAL_FLUX='from(bucket: "sensors")
  |> range(start: 1970-01-01T00:00:00Z)
  |> filter(fn: (r) => r._measurement == "environment" and r._field == "value")
  |> group(columns: ["city"])
  |> last()'
"${COMPOSE[@]}" exec -T influxdb influx query --raw --org "$INFLUX_ORG" --token "$TOKEN" "$HISTORICAL_FLUX" > "$HISTORICAL_CSV"
python3 - "$HISTORICAL_CSV" <<'PY'
import csv, sys
from datetime import datetime, timezone
rows, header = [], None
for record in csv.reader(open(sys.argv[1], encoding="utf-8", newline="")):
    if not record or not any(cell.strip() for cell in record):
        header = None
        continue
    if record[0].startswith("#"):
        continue
    if header is None:
        header = record
        continue
    row = dict(zip(header, record))
    if row.get("_time") and row.get("city"):
        rows.append(row)
by_city = {}
for row in rows:
    stamp = datetime.fromisoformat(row["_time"].replace("Z", "+00:00"))
    by_city[row["city"]] = max(stamp, by_city.get(row["city"], datetime.min.replace(tzinfo=timezone.utc)))
for city in ("Mati", "Szczecin"):
    assert city in by_city, f"No historical data for {city}"
    print(f"PASS: historical {city} newest={by_city[city].isoformat()}")
print("NOTE: use inventory.py snapshot/compare against the source to establish freshness at the backup boundary")
PY

echo "== Grafana dashboard and alert-rule inventory =="
python3 - "$SNAPSHOT_ROOT/grafana/grafana.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
dashboards = db.execute("SELECT COUNT(*) FROM dashboard").fetchone()[0]
rules = db.execute("SELECT COUNT(*) FROM alert_rule").fetchone()[0]
assert dashboards >= 1, "No restored dashboards"
assert rules >= 2, "Fewer than two restored alert rules"
print(f"PASS: restored Grafana database dashboards={dashboards} alert_rules={rules}")
PY

echo "== New reading: sensor -> MQTT TLS -> Telegraf -> InfluxDB =="
TEST_TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)
TEST_PAYLOAD=$(python3 - "$TEST_TIMESTAMP" <<'PY'
import json, sys
print(json.dumps({
    "schema_version": 1,
    "sensor_id": "SZCZ-TEMP-01",
    "city": "Szczecin",
    "sensor_type": "temperature",
    "timestamp_utc": sys.argv[1],
    "seq": 0,
    "value": 3.5,
    "unit": "C",
    "simulated": True,
    "test_token": "isolated-functional-restore-drill",
}, separators=(",", ":")))
PY
)
"${COMPOSE[@]}" run --rm --no-deps --entrypoint mosquitto_pub mosquitto \
  -h mosquitto -p 8883 --cafile /mosquitto/certs/ca.crt \
  -i SZCZ-TEMP-01 -u SZCZ-TEMP-01 -P "$SENSOR_PASSWORD" \
  -q 1 -t coil/szczecin/temperature/SZCZ-TEMP-01 -m "$TEST_PAYLOAD"

NEW_CSV=$EVIDENCE_DIR/new-reading.csv
FOUND=0
for _ in $(seq 1 45); do
  NEW_FLUX="from(bucket: \"sensors\")
    |> range(start: ${TEST_TIMESTAMP})
    |> filter(fn: (r) => r._measurement == \"environment\" and r._field == \"value\" and r.sensor_id == \"SZCZ-TEMP-01\")
    |> last()"
  if "${COMPOSE[@]}" exec -T influxdb influx query --raw --org "$INFLUX_ORG" --token "$TOKEN" "$NEW_FLUX" > "$NEW_CSV" 2>/dev/null; then
    if python3 - "$NEW_CSV" "$TEST_TIMESTAMP" >/dev/null 2>&1 <<'PY'
import csv, sys
from datetime import datetime
expected = datetime.fromisoformat(sys.argv[2].replace("Z", "+00:00"))
rows, header = [], None
for record in csv.reader(open(sys.argv[1], encoding="utf-8", newline="")):
    if not record or not any(cell.strip() for cell in record):
        header = None
        continue
    if record[0].startswith("#"):
        continue
    if header is None:
        header = record
        continue
    row = dict(zip(header, record))
    if row.get("_time"):
        rows.append(row)
assert any(datetime.fromisoformat(row["_time"].replace("Z", "+00:00")) == expected and abs(float(row["_value"]) - 3.5) < 1e-9 for row in rows)
PY
    then FOUND=1; break; fi
  fi
  sleep 2
done
[[ $FOUND -eq 1 ]] || { echo "FAIL: new reading did not reach InfluxDB." >&2; exit 1; }
echo "PASS: new reading reached InfluxDB at $TEST_TIMESTAMP through the isolated MQTT/Telegraf path"
printf 'NEW_READING_TIMESTAMP=%s\n' "$TEST_TIMESTAMP" > "$EVIDENCE_DIR/new-reading-result.txt"

FINAL_CHECK_ISO=$(date -Is)
RTO_SECONDS=$(( $(date +%s) - $(date -d "$RESTORE_START" +%s) ))
printf 'PASS: all functional checks passed. RTO from original restic start: %s seconds; active drill time is recorded separately.\n' "$RTO_SECONDS"
