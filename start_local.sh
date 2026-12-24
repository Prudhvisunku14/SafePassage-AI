#!/usr/bin/env bash
# SafePassage (ReliefRoute) on one Linux or macOS machine, needing only Git and Docker. On Windows use start_local.bat.
#
#   bash start_local.sh                  start everything, then open http://localhost:3000
#   bash start_local.sh --demo           with simulated drivers for a presentation (stays on until --demo-off)
#   bash start_local.sh --demo-off       remove the simulated drivers and start normally
#   bash start_local.sh --data-dir DIR   keep the map data somewhere else (remembered in safepassage.env)
#   bash start_local.sh status | stop    stop keeps all data
#   Also: --no-browser --rebuild --refresh-map --skip-checks
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
ENV_PATH="$REPO/safepassage.env"
TEMPLATE="$REPO/env/local.env.example"
URL=http://localhost:3000
STEP="starting"
FAILED=""
ACTION=start DEMO=0 DEMO_OFF=0 DATA_ARG="" BROWSER=1 REBUILD=0 REFRESH=0 CHECKS=1

while [ $# -gt 0 ]; do
  case "$1" in
    start | stop | status) ACTION="$1" ;;
    --demo) DEMO=1 ;;
    --demo-off) DEMO_OFF=1 ;;
    --data-dir) shift; DATA_ARG="${1:?--data-dir needs a folder}" ;;
    --no-browser) BROWSER=0 ;;
    --rebuild) REBUILD=1 ;;
    --refresh-map) REFRESH=1 ;;
    --skip-checks) CHECKS=0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

say() { printf '%s\n' "$*"; }
step() { STEP="$1"; printf '\n==> %s\n' "$1"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '    WARNING: %s\n' "$*"; }
fail() { printf '    %s\n' "$*" >&2; exit 1; }

on_exit() {
  code=$?
  [ "$code" = 0 ] && return
  printf '\nFAILED while: %s\n' "$STEP" >&2
  if [ -n "$FAILED" ] && [ -f "$ENV_PATH" ]; then
    say "Last log lines of$FAILED:"
    # shellcheck disable=SC2086
    dc logs --no-color --tail 25 $FAILED || true
  fi
  [ "$ACTION" = start ] && say "The application is NOT ready. Fix the cause and run the same command again. Help: README.md, Troubleshooting."
}
trap on_exit EXIT

# ---------------------------------------------------------------- env file

get() { [ -f "$ENV_PATH" ] && sed -n "s/^$1=//p" "$ENV_PATH" | tail -n 1 | tr -d '\r' || true; }

put() {
  VALUE="$2" awk -v name="$1" 'index($0, name "=") == 1 { print name "=" ENVIRON["VALUE"]; found = 1; next } { print }
    END { if (!found) print name "=" ENVIRON["VALUE"] }' "$ENV_PATH" > "$ENV_PATH.tmp"
  mv "$ENV_PATH.tmp" "$ENV_PATH"
  chmod 600 "$ENV_PATH"
}

secret() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }

init_env() {
  if [ ! -f "$ENV_PATH" ]; then
    tr -d '\r' < "$TEMPLATE" > "$ENV_PATH"
    chmod 600 "$ENV_PATH"
    note "created safepassage.env"
    for old in backend/.env infra/deploy/local.env; do
      [ -f "$REPO/$old" ] || continue
      # Messaging keys are left out on purpose: they send real SMS and email, so they are only set by hand.
      for name in GEMINI_API_KEY LLM_MODEL FIRMS_MAP_KEY LANGFUSE_PUBLIC_KEY LANGFUSE_SECRET_KEY; do
        value="$(sed -n "s/^$name=//p" "$REPO/$old" | tail -n 1 | tr -d '\r')"
        if [ -n "$value" ] && [ -z "$(get "$name")" ]; then put "$name" "$value"; note "copied $name from $old"; fi
      done
    done
  fi
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in [A-Z]*=*) grep -q "^${line%%=*}=" "$ENV_PATH" || put "${line%%=*}" "${line#*=}" ;; esac
  done < "$TEMPLATE"
  for name in POSTGRES_PASSWORD APP_DB_PASSWORD REDIS_PASSWORD OPERATOR_TOKEN; do
    [ -n "$(get "$name")" ] || put "$name" "$(secret 32)"
  done
  [ -n "$(get ENROLMENT_CODE)" ] || put ENROLMENT_CODE "$(secret 8)"
  PREVIOUS_DATA="$(get DATA_DIR)"
  if [ -n "$DATA_ARG" ]; then
    mkdir -p "$DATA_ARG"
    put DATA_DIR "$(cd "$DATA_ARG" && pwd)"
  elif [ -z "$(get DATA_DIR)" ]; then
    put DATA_DIR "$REPO/.safepassage-data"
  fi
  [ "$DEMO" = 0 ] || put DEMO_FLEET true
}

# ---------------------------------------------------------------- docker

dc() {
  local profile=""
  [ "$(get DEMO_FLEET)" != true ] || profile="--profile demo"
  # shellcheck disable=SC2086
  ENV_FILE="$ENV_PATH" docker compose -p safepassage -f "$REPO/infra/deploy/docker-compose.prod.yml" \
    -f "$REPO/infra/deploy/docker-compose.quickstart.yml" --env-file "$ENV_PATH" $profile "$@"
}

docker_up() { docker version --format '{{.Server.Version}}' > /dev/null 2>&1; }

check_docker() {
  command -v docker > /dev/null || fail "Docker is not installed: https://docs.docker.com/get-docker/"
  version="$(docker compose version --short 2> /dev/null)" || fail "Docker Compose v2 is missing."
  version="${version#v}"
  major="${version%%.*}" rest="${version#*.}"
  [ "$major" -gt 2 ] || { [ "$major" = 2 ] && [ "${rest%%.*}" -ge 24 ]; } || fail "Docker Compose $version is too old: 2.24 or later is needed."
  docker_up && return
  if [ "$(uname)" = Darwin ]; then
    note "starting Docker Desktop"
    open -a Docker || true
    for _ in $(seq 1 60); do docker_up && return; sleep 5; done
  fi
  fail "Docker is not running (Linux: sudo systemctl start docker; and your user must be in the docker group)."
}

images_built() {
  for image in safepassage-backend safepassage-frontend safepassage-mapdata; do
    docker image inspect "$image" > /dev/null 2>&1 || return 1
  done
}

check_resources() {
  [ "$CHECKS" = 1 ] || { warn "resource checks skipped"; return; }
  data="$(get DATA_DIR)"
  need_kb=2500000
  [ ! -f "$data/southern-zone-latest.osm.pbf" ] || need_kb=500000
  free_kb="$(df -Pk "$data" | awk 'NR == 2 { print $4 }')"
  if [ "$free_kb" -lt "$need_kb" ]; then
    [ -z "$DATA_ARG" ] || put DATA_DIR "$PREVIOUS_DATA"  # a folder that was turned down is not remembered
    fail "$data has $((free_kb / 1000000)) GB free; more is needed. Free space or use --data-dir."
  fi
  memory="$(docker info --format '{{.MemTotal}}')" || fail "The docker info command failed. Is the Docker engine running?"
  [ "$memory" -ge 3700000000 ] || fail "Docker has under 4 GB of memory; 6 GB or more is needed."
  [ "$memory" -ge 5900000000 ] || warn "Docker has under 6 GB of memory; builds or routing may fail."
}

check_port() {
  (exec 3<> /dev/tcp/127.0.0.1/3000) 2> /dev/null || return 0
  [ -n "$(dc ps --status running --quiet caddy 2> /dev/null)" ] || fail "Port 3000 is already in use. Stop what is using it, then run this again."
}

source_hash() {
  (
    cd "$REPO"
    paths="contracts/python contracts/db backend/app backend/migrations backend/requirements frontend/src frontend/public
      frontend/scripts infra/deploy infra/local infra/osm infra/valhalla frontend/package.json frontend/package-lock.json
      frontend/next.config.ts frontend/tsconfig.json"
    # shellcheck disable=SC2086
    list() { find $paths -type f ! -path '*/__pycache__/*' ! -path '*/maplibre/*' ! -path '*.egg-info/*' ! -name '*.env' "$@"; }
    { list -print | LC_ALL=C sort; list -print0 | LC_ALL=C sort -z | xargs -0 cat; get REGION_BBOX; } |
      { if command -v sha256sum > /dev/null; then sha256sum; else shasum -a 256; fi; } | awk '{print $1}'
  )
}

state_of() { dc ps -a --format '{{.Service}} {{.State}} {{.Health}}' 2> /dev/null | awk -v s="$1" '$1 == s { print $2, $3; exit }'; }

wait_services() {
  deadline=$(($(date +%s) + $1))
  shift
  while true; do
    waiting=""
    for service in "$@"; do
      read -r state health <<< "$(state_of "$service")"
      case "$state" in exited | dead | restarting) FAILED=" $service"; fail "The $service service stopped while starting ($state)." ;; esac
      if [ "$state" != running ] || { [ -n "$health" ] && [ "$health" != healthy ]; }; then waiting="$waiting $service"; fi
    done
    [ -n "$waiting" ] || return 0
    [ "$(date +%s)" -le "$deadline" ] || { FAILED="$waiting"; fail "Not healthy in time:$waiting"; }
    sleep 5
  done
}

# Prints the router's reply to a Vijayawada to Guntur truck route, or nothing while it is not listening yet.
route_reply() {
  printf '%s' '{"locations":[{"lat":16.5062,"lon":80.648},{"lat":16.3067,"lon":80.4365}],"costing":"truck"}' |
    dc exec -T valhalla curl -sS --max-time 60 -X POST http://localhost:8002/route -H 'Content-Type: application/json' --data-binary @- 2> /dev/null || true
}
route_km() { printf '%s' "$1" | sed -n 's/.*"summary":{[^}]*"length":\([0-9.]*\).*/\1/p'; }
route_error() { printf '%s' "$1" | sed -n 's/.*"error":"\([^"]*\)".*/\1/p'; }
# A changed REGION_BBOX may leave the test route's two towns outside the map.
route_in_region() { get REGION_BBOX | awk -F, '{ exit !($1 <= 80.4365 && $2 <= 16.3067 && $3 >= 80.648 && $4 >= 16.5062) }'; }

wait_router() {
  FAILED=" valhalla"
  start="$(date +%s)" minutes=0 refusals=0
  while true; do
    reply="$(route_reply)"
    km="$(route_km "$reply")"
    [ -z "$km" ] || { FAILED="" ROUTING="Vijayawada to Guntur: $km km"; return 0; }
    error="$(route_error "$reply")"
    if [ -n "$error" ]; then
      # The router is listening, so its road graph is built: more waiting will not change its answer.
      route_in_region || { FAILED="" ROUTING="no test route: REGION_BBOX leaves out Vijayawada and Guntur"; return 0; }
      refusals=$((refusals + 1))
      [ "$refusals" -lt 6 ] || fail "The router is running but refuses the test route: $error. --refresh-map downloads the map again."
    fi
    read -r state _ <<< "$(state_of valhalla)"
    [ "$state" = running ] || fail "The router stopped while building its road graph. Low memory is the usual reason."
    now=$((($(date +%s) - start) / 60))
    [ "$now" -lt 60 ] || fail "The router did not answer within 60 minutes."
    [ "$now" -le "$minutes" ] || { minutes=$now; note "still building the road graph ($now min; the first run takes 5 to 20)"; }
    sleep 10
  done
}

web_problems() {
  curl -fsS -m 20 -o /dev/null "$URL/" 2> /dev/null || echo "$URL is not answering"
  health="$(curl -fsS -m 15 "$URL/health" 2> /dev/null || true)"
  case "$health" in *'"postgres":"ok"'*'"redis":"ok"'*) ;; *) echo "/health does not report PostgreSQL and Redis as ok" ;; esac
  case "$(curl -fsS -m 15 "$URL/api/status" 2> /dev/null || true)" in
    *hazards_active*) ;; *) echo "/api/status is not answering through the web address" ;;
  esac
}

stop_demo() {
  [ "$(get DEMO_FLEET)" = true ] || return 0
  step "Removing the simulated drivers"
  dc stop demo-fleet
  printf 'X-Operator-Token: %s' "$(get OPERATOR_TOKEN)" | curl -fsS -m 30 -X DELETE -H @- "$URL/api/demo" > /dev/null ||
    fail "The application must be running to remove the simulated drivers: start it, then use --demo-off."
  dc rm -f demo-fleet
  put DEMO_FLEET false
}

start() {
  step "Checking Docker"
  check_docker
  step "Preparing settings"
  init_env
  data="$(get DATA_DIR)"
  mkdir -p "$data/osm" "$data/valhalla"
  # The default folder sits inside the checkout: it ignores itself, so map files never show up in git.
  case "$data/" in "$REPO"/*) printf '*\n' > "$data/.gitignore" ;; esac
  note "settings: safepassage.env    map data: $data"
  [ -n "$(get GEMINI_API_KEY)" ] || note "no GEMINI_API_KEY: plans will use the labelled RULE-BASED text"
  step "Checking disk, memory and port 3000"
  check_resources
  check_port
  dc config --quiet
  [ "$DEMO_OFF" = 0 ] || stop_demo

  step "Building the application images"
  hash="$(source_hash)"
  if [ "$REBUILD" = 0 ] && images_built && [ "$(cat "$data/images.stamp" 2> /dev/null || true)" = "$hash" ]; then
    note "unchanged since the last start"
  else
    for service in mapdata api frontend; do
      note "building $service"
      dc --profile tools build "$service"
    done
    printf '%s' "$hash" > "$data/images.stamp"
  fi
  step "Downloading the database, cache, web server and router images"
  dc pull --quiet --policy missing db redis caddy valhalla

  step "Preparing map data (first run downloads about 560 MB)"
  if [ "$REFRESH" = 1 ]; then export REFRESH_MAP=1; dc stop valhalla; fi
  if [ -n "$(dc ps --status running --quiet valhalla 2> /dev/null)" ]; then export ROUTER_RUNNING=1; fi
  dc --profile tools run --rm mapdata

  step "Starting PostgreSQL and Redis"
  FAILED=" db redis"
  dc up -d db redis
  wait_services 240 db redis
  # The password is fixed when the database volume is first made; keep it in step with safepassage.env.
  printf "ALTER USER reliefroute PASSWORD '%s';\n" "$(get POSTGRES_PASSWORD | sed "s/'/''/g")" |
    dc exec -T db psql -U reliefroute -d reliefroute -q -v ON_ERROR_STOP=1

  step "Starting the router"
  FAILED=" valhalla"
  dc up -d valhalla
  wait_router
  changed="$(dc exec -T -e VALHALLA_CONFIG=/custom_files/valhalla.json valhalla python3 /opt/raise_limits.py)"
  if [ "$changed" = changed ]; then
    note "raised the limits for hazard polygons; restarting the router"
    dc restart valhalla
    wait_router
  fi
  dc exec -T valhalla touch /custom_files/tiles.ok
  note "router ready ($ROUTING)"

  step "Running database migrations"
  FAILED=" db"
  dc run --rm migrate

  step "Starting the API, workers and web app"
  services="api ingestion brain frontend caddy"
  [ "$(get DEMO_FLEET)" != true ] || services="$services demo-fleet"
  FAILED=" $services"
  # shellcheck disable=SC2086
  dc up -d $services
  # shellcheck disable=SC2086
  wait_services 420 $services

  step "Checking the application"
  for _ in $(seq 1 12); do
    problems="$(web_problems)"
    [ -n "$problems" ] || break
    sleep 5
  done
  [ -z "$problems" ] || fail "$problems"
  FAILED=""
  say ""
  say "SafePassage is ready: $URL"
  note "on a new database, wait about 10 minutes before a drill: hospitals, schools and ration stock are still loading"
  [ "$(get APP_ENV)" != production ] || note "APP_ENV=production: approve the first duty officer with OPERATOR_TOKEN from safepassage.env"
  [ "$(get DEMO_FLEET)" != true ] || note "DEMO MODE: drivers, number plates and truck GPS are SIMULATED. Turn off with --demo-off."
  note "status: bash start_local.sh status    stop: bash start_local.sh stop"
  if [ "$BROWSER" = 1 ]; then
    if command -v xdg-open > /dev/null; then xdg-open "$URL" > /dev/null 2>&1 || true
    elif command -v open > /dev/null; then open "$URL" || true; fi
  fi
}

status() {
  check_docker
  [ -f "$ENV_PATH" ] || fail "Not set up yet. Run: bash start_local.sh"
  bad=0
  services="db redis valhalla api ingestion brain frontend caddy"
  [ "$(get DEMO_FLEET)" != true ] || services="$services demo-fleet"
  for service in $services; do
    read -r state health <<< "$(state_of "$service")"
    printf '  %-11s %s %s\n' "$service" "${state:-not created}" "$health"
    if [ "$state" != running ] || { [ -n "$health" ] && [ "$health" != healthy ]; }; then bad=$((bad + 1)); fi
  done
  reply="$(route_reply)"
  km="$(route_km "$reply")"
  if [ -n "$km" ]; then say "  routing     a test route works ($km km)"
  elif [ -n "$(route_error "$reply")" ] && ! route_in_region; then say "  routing     answering (no test route inside REGION_BBOX)"
  else say "  routing     NOT planning routes"; bad=$((bad + 1)); fi
  problems="$(web_problems)"
  if [ -n "$problems" ]; then say "$problems"; bad=$((bad + 1)); else say "  web         $URL, /health and /api/status are ok"; fi
  [ "$(get DEMO_FLEET)" != true ] || say "  DEMO MODE is on: simulated drivers"
  [ "$bad" = 0 ] || fail "$bad problem(s). Logs: docker compose -p safepassage logs --tail 50 <service>"
}

[ "$DEMO" = 0 ] || [ "$DEMO_OFF" = 0 ] || { echo "Use --demo or --demo-off, not both." >&2; exit 2; }
# A shell variable would override safepassage.env in Compose (DATA_DIR, for one): the file decides.
while IFS= read -r line; do
  case "$line" in [A-Z]*=*) unset "${line%%=*}" ;; esac
done < "$TEMPLATE"

case "$ACTION" in
  start) start ;;
  stop)
    check_docker
    [ -f "$ENV_PATH" ] || { say "Nothing to stop."; exit 0; }
    dc --profile demo --profile tools stop
    say "Stopped. The database, accounts, plans and map data are kept."
    ;;
  status) status ;;
esac
