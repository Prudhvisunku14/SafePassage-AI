# ReliefRoute (SafePassage)

## Quick start (Windows)

Install [Git](https://git-scm.com/) and [Docker Desktop](https://www.docker.com/products/docker-desktop/), then in PowerShell:

```powershell
git clone https://github.com/Prudhvisunku14/SafePassage-AI.git
cd SafePassage-AI
.\start_local.bat
```

The first run builds the app and prepares the road map (a 536 MB download), then opens http://localhost:3000. Create an account on the Sign up page. No API key, Python, Node or database install is needed. More in [Run it on your PC](#run-it-on-your-pc).

## What it is

**The problem:** when a cyclone or flood hits Andhra Pradesh, relief officers must quickly work out who is cut off, what those people need, where real stock is, and which roads are still safe.
**Who it's for:** district duty officers who plan relief, the truck drivers who carry it, and the suppliers who hold stock.
**What it does:** it reads live government hazard alerts, estimates the water and food an affected area needs, finds real stock (including government ration stock), and plans truck routes that keep clear of the hazard.
**Who decides:** a safety check tests every plan. Plans approve themselves only by plain rules, and anything unclear waits for a duty officer before it is dispatched to the driver's phone.
**Where it stands:** a working prototype built for a Gen-AI buildathon. It runs live from one laptop, and has not been deployed for real use. See [Known limitations](#known-limitations).

![The operations dashboard: live numbers, a dispatched route around a flood drill at Vijayawada, and the plan's brief](docs/images/dashboard.png)

## From alert to driver

```mermaid
flowchart LR
  A["Live hazard alerts<br/>NDMA SACHET, GDACS, rainfall"] --> B["Triage<br/>(Sentinel)"]
  B --> C["Demand estimate<br/>census population x Sphere standards"]
  C --> D["Stock sourcing<br/>government PDS stock, supplier check-ins"]
  D --> E["Route plan<br/>OR-Tools + Valhalla, around the hazard"]
  E --> F{"Critic check<br/>hazards, capacity, time"}
  F -- "rejected with the exact violation (up to 3 tries)" --> E
  F -- passes --> G{"Approval<br/>rules, or a duty officer"}
  G -- approved --> H["Dispatch<br/>orders, purchase orders, Telugu instructions"]
  H --> I["Driver app<br/>route and live GPS"]
  I -- "off route, offline, or the hazard grows" --> E
```

1. **Triage (Sentinel)** reads an alert and decides how urgent it is. A severe flood-type alert, or a drill drawn by an operator, starts a plan by itself.
2. **Demand estimate (Needs)** turns the census population in the zone into water and food per relief point, using Sphere humanitarian standards: 15 L of water and 2,100 kcal of food per person per day.
3. **Stock sourcing (Procurement)** finds the nearest real stock and splits it across suppliers. If there isn't enough, the shortfall goes to a person; nothing is invented.
4. **Route plan** solves the pickups and deliveries with OR-Tools on Valhalla's road graph, with the hazard polygons excluded.
5. **Critic** re-checks every route against the current hazards, truck capacity and time limits, and sends it back with the exact violation.
6. **Approval.** Plain rules in [`backend/app/agents/approval.py`](backend/app/agents/approval.py) decide whether a plan can go by itself. A real extreme alert, stale hazard data, an unverified supplier, the AI being unsure or unavailable, a route close to a hazard, and several other reasons each send it to a duty officer. The AI can add a person but never remove one. `AUTO_APPROVE=false` sends every plan to a person. The plan is re-checked after approval, so a stale one is never dispatched.
7. **Dispatch** writes orders and routes exactly once, translates driver instructions into Telugu (checking that every number survives), and creates purchase-order PDFs.
8. **Route Monitor** follows each truck by GPS. A truck going off route or offline, or a hazard spreading across the road, starts a replan.

**LLMs reason, solvers compute.** Gemini triages alerts, writes the brief for the duty officer and translates driver instructions. OR-Tools plans the routes and Shapely checks them. The LLM never supplies a coordinate, distance or stock figure.

## Run it on your PC

`start_local.bat` runs the whole stack in Docker: PostGIS, Redis, the Valhalla router, the API, both workers, the web app and the Caddy proxy. Only http://localhost:3000 is published, and only to your own machine.

### What you need

- Windows 10 or 11 (64-bit), Git, and Docker Desktop with Compose 2.24 or later.
- Memory: 16 GB in the PC is comfortable. Docker needs at least 3.5 GB; 6 GB or more is recommended.
- Disk: 12 GB free for Docker on the first run (the images it ends up with are about 3 GB), about 1 GB for map data, and a few GB free on C: for Windows itself.
- Port 3000 free.

### First run

The launcher checks Docker, disk, memory and the port; creates `safepassage.env` with generated secrets; builds the images; downloads the Andhra Pradesh map and prepares facilities, boundaries and routing tiles; starts the database and router; applies migrations; starts the application; and opens the browser only after the web app, `/health` and `/api/status` answer. If a step fails it says which, shows that service's log, and leaves the app marked not ready.

**First run:** expect 15 to 30 minutes, mostly downloads (the container images and the 536 MB map). That is an estimate; it was not timed on a clean PC. On the test PC, with the base images already downloaded, a first run took about 10 minutes and the road graph about 3 of them, and later starts, which reuse the images and the map, under a minute.

Live sources fill in during the first 10 minutes. **On a new database, wait for that before drawing a drill:** hospitals, schools, shelters and ration stock are still loading, so an early plan can end as "unreachable". One source that cannot be reached shows as stale or unavailable; nothing is made up to fill the gap.

### Settings and API keys

`safepassage.env` appears in the repo folder after the first run (from [env/local.env.example](env/local.env.example), and ignored by git). Edit it, then run `.\start_local.bat` again. Values you set are never overwritten.

- **Gemini (optional).** Get a key at [Google AI Studio](https://aistudio.google.com/apikey), set `GEMINI_API_KEY=`, and start again. Without a key, plans still work and their text is labelled RULE-BASED.
- **Other integrations** (NASA FIRMS, Langfuse, Twilio, SMTP) stay off until set. Twilio and SMTP send **real** messages once set; drills stay silent unless `DRILL_SEND_MESSAGES=true`.

### Map data on another drive

```powershell
.\start_local.bat -DataDir D:\safepassage-data
```

The choice is remembered. The default is `.safepassage-data` inside the repo folder. Routing tiles, the database and accounts live in Docker volumes, on Docker's own disk.

### Commands

| Command | What it does |
|---|---|
| `.\start_local.bat` | Start everything and open the app. Safe to run again |
| `.\status_local.bat` | Health of every service, a test route and the web checks |
| `.\stop_local.bat` | Stop this project's containers. All data is kept |
| `.\start_local.bat -Demo` | Add simulated drivers for a presentation. Stays on until `-DemoOff` |
| `.\start_local.bat -DemoOff` | Remove the simulated drivers |
| `.\start_local.bat -Rebuild` | Rebuild the images |
| `.\start_local.bat -RefreshMap` | Download today's map (otherwise the cached one is kept) |

Also `-NoBrowser` and `-SkipResourceChecks`. On Linux and macOS use `bash start_local.sh` (`start`, `stop`, `status`, `--demo`, `--demo-off`, `--data-dir`); it has not been run on either yet.

### Local, demo and production

| | Local (`start_local`) | Demo (`-Demo`) | Production ([docs/deploy.md](docs/deploy.md)) |
|---|---|---|---|
| Who can reach it | This PC only | This PC only | The internet, over HTTPS |
| New accounts | Work at once (`APP_ENV=development`) | Work at once | Duty officers and drivers wait for approval |
| Drivers and GPS | Real phones only | Simulated trucks, labelled `TEST-SIM-GPS` | Real phones only |
| Secrets | Generated for you | Generated for you | You set them; weak ones are refused |

The hazards, stock figures and road routes come from the same code and sources in all three. In demo mode only the drivers, number plates and truck positions are simulated; [docs/demo-script.md](docs/demo-script.md) walks through it.

## Troubleshooting

The launcher's last lines name the step that failed. The full container log is in `startup-failure.log` in the map data folder.

| What you see | What to do |
|---|---|
| "Docker Desktop is not running" | Start Docker Desktop, wait for "Engine running", run again |
| "Port 3000 is already in use" | Stop the program or container it names |
| "... GB free; ... is needed" | Free space, or move the map data with `-DataDir` |
| "networks have overlapping IPv4" | Set `EDGE_PREFIX=10.99.57` (any unused range) in `safepassage.env` |
| "The paging file is too small", "cannot allocate memory", a build ending in `EOF`, or "Docker's Linux virtual machine crashed" | Windows ran out of memory. Close large programs; let Windows size the pagefile and keep several GB free on C: (System Properties > Advanced > Performance > Settings > Advanced > Virtual memory). To limit Docker, put `[wsl2]` and `memory=4GB` in `%USERPROFILE%\.wslconfig`, then `wsl --shutdown` |
| `unknown shorthand flag: 'p' in -p` | Docker's `compose` command did not load, seen when Windows was nearly out of memory. Close large programs and run again |
| "The router stopped" or "keeps restarting" | Give Docker more memory, then run again |
| "The router is running but refuses the test route" | Run `.\start_local.bat -RefreshMap` |
| Downloads fail | Check the connection and run again; a partly downloaded map resumes |
| Data Sources shows stale or unavailable | Normal for the first 10 minutes. After that the source itself is down or rate-limiting |
| A new plan ends "unreachable: no safe relief point" | On a new database the facilities may still be loading. Wait about 10 minutes and draw the drill again |
| Plans say RULE-BASED | No Gemini key is set, or Gemini could not be reached |

## Architecture

```mermaid
flowchart LR
  subgraph Sources[Live sources]
    S1[NDMA SACHET alerts]
    S2[GDACS]
    S3[Open-Meteo rainfall]
    S4[AePDS PDS stock]
    S5[OSM roads, facilities, census tags]
    S6[Supplier check-ins]
    S7[Driver phones: GPS]
  end
  subgraph Senses[Senses: deterministic, no LLM]
    I[Pollers with breakers and staleness tags]
    T[Telemetry API]
    P[Supplier portal]
  end
  DB[(PostGIS)]
  R{{Redis Streams}}
  subgraph Brain[Brain: LangGraph with Postgres checkpoints]
    G[Sentinel, Needs, Procurement,<br/>Route Planner, Critic, Brief]
    H{Approval: rules or a person}
    V[Re-check, then Dispatcher]
    M[Route Monitor]
  end
  VH[Valhalla road graph]
  OR[OR-Tools VRP + Shapely]
  LLM[Gemini]
  UI[Web app: dashboard, driver and supplier screens]

  S1 & S2 & S3 & S4 & S5 --> I --> DB
  S6 --> P --> DB
  S7 --> T --> DB
  I & T & P --> R
  R --> G --> H --> V
  R --> M -->|deviation| G
  G <--> VH
  G <--> OR
  G <--> LLM
  V --> DB
  DB --> UI
  R --> UI
  UI -->|approve| H
```

Ingestion is deterministic and never calls the LLM. Every step a plan takes is written to `agent_events` with the source IDs it used, and the dashboard streams them over SSE. [docs/brain.md](docs/brain.md) and [docs/senses.md](docs/senses.md) have the detail.

### Data sources

| Source | Used for | Status |
|---|---|---|
| [NDMA SACHET](https://sachet.ndma.gov.in/) (CAP) | Official alerts | Live. When SACHET rate-limits polygon downloads, alerts are placed on OSM boundaries by their area names, and labelled as such |
| [GDACS](https://www.gdacs.org/) | Cyclones and floods | Live |
| [Open-Meteo](https://open-meteo.com/) | Forecast rainfall, classified with IMD 24 h categories | Live |
| [AePDS](https://aepos.ap.gov.in/) | Real PDS rice and dal stock per mandal | Live, every 6 h. Pickup points are approximate because shop locations are not published |
| OpenStreetMap ([Geofabrik](https://download.geofabrik.de/asia/india.html)) | Roads, facilities, admin boundaries, census population tags | Official extract. Overpass is tried first for facilities |
| Supplier portal, WhatsApp | Stock reported by real suppliers | Portal live. WhatsApp needs Twilio credentials |
| Driver screen | Real phone GPS | Live |
| NASA FIRMS | Fires | Code ready, off until `FIRMS_MAP_KEY` is set |
| IMD direct, CWC/India-WRIS, Data.gov.in godowns | | **Not wired.** IMD's rainfall categories are applied to Open-Meteo instead |

Sources that are down show as `DATA STALE` on the dashboard, and existing rows are kept. Nothing is filled in with guesses.

## Stack

| Layer | What |
|---|---|
| Web app | Next.js 16, React 19, MapLibre GL 6, TypeScript. One app for sign-in, `/dashboard`, `/driver` and `/supplier` |
| API and workers | Python 3.12, FastAPI, asyncpg, Pydantic 2 |
| Planning | LangGraph with a Postgres checkpointer, OR-Tools (vehicle routing), Shapely (geometry checks), Gemini (reasoning and translation, with labelled rule-based fallbacks) |
| Data | PostgreSQL 16 with PostGIS, Redis Streams |
| Roads | Valhalla, self-hosted, on an OSM extract clipped to Andhra Pradesh |
| Production | Docker Compose behind Caddy on one machine ([docs/deploy.md](docs/deploy.md)); the web app can also run on Vercel, with the API on Render |
| CI | GitHub Actions: backend tests on PostGIS and Redis, the no-fake-data audit, type check, lint, build, browser tests, and dependency audits ([ci.yml](.github/workflows/ci.yml)) |

## How it was built

For a Gen-AI buildathon, in two halves that share frozen contracts:

- **Brain**: the planning engine. Agents, the LangGraph graph, solvers, routing, dispatch and the plans API.
- **Senses & Face**: live data ingestion, vehicle telemetry, the supplier portal, the web app with its live map and driver screen, and the infrastructure.

[contracts/](contracts/README.md) holds the shared agreement: the database schema, the Redis Streams event catalogue, the OpenAPI REST contract and a Python package both halves import. Changes are written up in [contracts/requests/](contracts/requests/): 2 are approved and applied, and 10 are pending review. [docs/notes.md](docs/notes.md) collects what cost time to learn.

## Test results

Checked on 2026-12-24 on Windows 11, with Docker Desktop limited to 4 GB.

A fresh clone of this repository was ready at http://localhost:3000 628 seconds after `start_local.bat`, with Docker's base images already downloaded.

| Check | Result |
|---|---|
| Frontend: install, type check, lint, production build | Passed |
| Driver offline queue (`node --test tests/queue.test.mjs`) | 6 of 6 passed |
| `npm audit` | 0 vulnerabilities |
| Browser tests, development mode with routing | 28 passed, 14 skipped |
| Browser tests, production mode | 9 passed, 1 skipped (email, run separately: passed) |
| Browser tests, demo mode | 9 passed, 1 failed: it needs a Gemini key |
| Backend `pytest`, with PostGIS, Redis and the road graph | **612 passed, 2 failed, 2 skipped** |
| No fake data in runtime code, secret scan of the whole history | 0 findings |
| `pip-audit` | Fails: `orjson` and `pillow` advisories with no fixed release |

The 2 backend failures need a live SACHET alert inside Andhra Pradesh, and none was listed during the run.

The full record, including what was not tested, is in [docs/LOCAL_SETUP_AND_TEST_REPORT.md](docs/LOCAL_SETUP_AND_TEST_REPORT.md).

## Known limitations

- **No real water stock.** There is no public source for drinking-water stock, so water reaches a plan only through a supplier's check-in. [`infra/demo/seed_demo_water.py`](infra/demo/seed_demo_water.py) can add 50,000 L for a demo. Its suppliers are named "DEMO SEED (not real stock)" and stay unverified, so any plan that uses them always waits for a person. If you use it, say so.
- **Population is an estimate.** It comes from OSM census tags, which cover about 2.7% of settlements, so rural areas are undercounted. A city or town is scaled by the share of its mandal that the zone covers, which assumes people are spread evenly; a zone that covers a whole mandal counts the whole city, and villages count in full. Every plan shows its coverage.
- **Real phones are unproven.** Closed-loop runs used simulated vehicles or a browser with an emulated location. Background GPS, screen-off behaviour and a real dead zone are untested.
- **Approval is by rule by default** (`AUTO_APPROVE=true`). Clear plans are dispatched without a person. Before approving, a duty officer sees the demand, the safety result and the summary, but not the proposed routes or orders: those are written only at dispatch.
- **Not deployed for real use.** The production compose stack has not run on a server with a real domain or certificate.
- **The API contract lags the code.** `contracts/openapi.yaml` does not yet describe the endpoints added by the pending requests.
- **Messages.** SMS and WhatsApp use Twilio. No real message has been sent, and drills send nothing by design. Email works against a test SMTP server; delivery through a real provider is untested.
- **Data gaps.**
  - SACHET blocks polygon downloads when they come too fast, so alerts are often placed on OSM boundaries by their area names, labelled as such.
  - PDS stock sits at a point inside each mandal, because shop locations aren't published.
  - About 36 AePDS offices are skipped because their names can't be matched with certainty.
  - NASA FIRMS fire data is off until a valid `FIRMS_MAP_KEY` is set.
  - IMD direct, CWC/India-WRIS and Data.gov.in godowns are not wired.
- **Planning limits.** If a supplier is cut off after dispatch, the goods are escalated to a person, not bought elsewhere. Crash recovery assumes one brain worker. Telugu and Hindi voice depend on the voices installed on the driver's phone.
- **Python advisories.** `orjson` and `pillow`, both indirect dependencies, have published advisories with no fixed release as of 2026-12-24, so the dependency audit in CI reports them.

## Developer setup

Only for working on the code; to run the app, use the [quick start](#quick-start-windows). You need Docker Desktop with 6 to 8 GB of RAM, Python 3.12 with [`uv`](https://docs.astral.sh/uv/), Node 22, and a [Gemini API key](https://aistudio.google.com/apikey). Allow about 12 GB of disk. The map data lives outside the repo, in `~/reliefroute-data`.

```bash
git clone https://github.com/Prudhvisunku14/SafePassage-AI.git && cd SafePassage-AI
```

**1. Build the map data** (about 15 minutes; needs `osmium-tool`).

```bash
infra/valhalla/build.sh && infra/osm/extract_facilities.sh && infra/osm/extract_places_admin.sh
```

No `osmium` (Windows)? Run the same scripts in a throwaway container from PowerShell:

```powershell
docker run --rm -e DATA_DIR=/data -v "$HOME\reliefroute-data:/data" -v "${PWD}\infra:/infra:ro" debian:bookworm-slim sh -c "apt-get update -qq && apt-get install -y -qq --no-install-recommends bash curl ca-certificates osmium-tool && bash /infra/valhalla/build.sh && bash /infra/osm/extract_facilities.sh && bash /infra/osm/extract_places_admin.sh"
```

**2. Start the services.** The first Valhalla start builds the road graph: about 5 minutes on Linux and macOS, 20 or more on Windows.

```bash
docker compose --profile routing up -d
python3 infra/valhalla/raise_limits.py && docker compose restart valhalla    # required
```

If Windows refuses port 55432 (`bind: An attempt was made to access a socket...`), it has reserved that port. Create a root `.env` with `DB_HOST_PORT=15432` and use that port in `backend/.env`.

**3. Install and configure.**

```bash
uv venv --python 3.12 ~/reliefroute-venv
uv pip install --python ~/reliefroute-venv/bin/python -e contracts/python \
  -r backend/requirements/brain.txt -r backend/requirements/senses.txt -r backend/requirements/dev.txt
cp env/dev.env.example backend/.env                               # then set GEMINI_API_KEY
(cd frontend && npm install && cp .env.example .env.local)
```

On Windows the interpreter is `~/reliefroute-venv/Scripts/python.exe`.

**4. Run.** From `backend/`, each in its own terminal, plus `npm run dev` in `frontend/`. On Windows, replace `bin/python` and `bin/uvicorn` with `Scripts/python.exe` and `Scripts/uvicorn.exe`.

```bash
~/reliefroute-venv/bin/python -m app.core.migrate
~/reliefroute-venv/bin/uvicorn app.main:app --port 8000
~/reliefroute-venv/bin/python -m app.ingestion.worker
~/reliefroute-venv/bin/python -m app.graph.worker
```

| What | Where |
|---|---|
| ReliefRoute, for everyone | http://localhost:3000 |
| API docs | http://localhost:8000/docs |

The AePDS stock download takes 5 to 10 minutes after the first start.

**On a phone.** A browser gives GPS only over HTTPS, and the road graph covers only Andhra Pradesh. A phone inside the state needs an HTTPS address, such as the VM in [docs/deploy.md](docs/deploy.md). Set `APP_ENV=production` before making any local stack reachable from outside this PC.

## Running tests

Backend, from `backend/`. Integration tests make and drop their own scratch databases, so point them at the development Postgres's `postgres` database. They skip when these URLs are unset, and the routing tests skip without `VALHALLA_URL`.

```bash
cd backend
TEST_DATABASE_URL=postgresql://reliefroute:<password>@localhost:55432/postgres \
TEST_REDIS_URL=redis://localhost:6380/15 VALHALLA_URL=http://localhost:8002 \
~/reliefroute-venv/bin/python -m pytest -q

~/reliefroute-venv/bin/python -m pytest -q -m "not integration"   # unit tests only, no services needed
```

Use port 15432 if you set `DB_HOST_PORT=15432`. The password is the one in `backend/.env`. The whole suite takes 30 to 60 minutes. `tests/*/chaos/` breaks dependencies on purpose: closed ports, servers that hang, garbage from the LLM, and workers dying mid-plan.

Web app, from `frontend/`:

```bash
node --test tests/queue.test.mjs          # the driver's offline GPS queue
npx tsc --noEmit && npx eslint src
OPERATOR_TOKEN=<from backend/.env> npm run test:e2e   # Playwright, against a running stack
```

`E2E_ROUTING=1` adds the drill-to-driver test, and `E2E_DEMO=1` adds the presentation-mode tests. Don't run the browser tests and the backend suite at the same time: they slow each other into false timeouts.

The audit for fake data in runtime code is `python contracts/tools/audit_runtime.py`.

## Deploying

| Option | Guide |
|---|---|
| One 8 GB VM with Docker, a domain and HTTPS, everything behind Caddy, with daily verified backups | [docs/deploy.md](docs/deploy.md) |
| Web app on Vercel, the rest on Render (`render.yaml`, paid plans) | [docs/deploy-vercel-render.md](docs/deploy-vercel-render.md) |

In production, the API refuses to start if a secret is missing or weak, so a deployment cannot end up open by accident. To try the production rules on your own PC, set `APP_ENV=production` in `safepassage.env` and run `start_local.bat` again. Neither option was deployed or tested for this release.

## Security

[docs/security.md](docs/security.md) covers what is protected, who can do what, how to deploy safely, what to do when a phone is lost or a token leaks, and what is not covered. In short:

- Everyone signs up and signs in with an email address, and lands on the screen for their role.
- Anyone can create a supplier account. Duty officer and driver accounts stay pending until an approved duty officer approves them.
- A phone can read only its own route, and an operator can revoke it.
- Drills never message real people unless `DRILL_SEND_MESSAGES=true`.
- New suppliers start unverified, and any plan that uses one needs a person.

## Repository

```
backend/app/agents     Needs, Procurement, Planner, Critic, approval rules, LLM reasoning
backend/app/graph      LangGraph wiring, Dispatcher, Route Monitor, Replanner, evacuations
backend/app/solvers    OR-Tools VRP, Shapely verification
backend/app/routing    Valhalla client
backend/app/ingestion  Pollers for every live source
backend/app/telemetry  Vehicle registration, GPS, driver reports
backend/app/suppliers  Supplier portal
contracts/             Database schema, events and REST contract shared by both halves
frontend/              The web app: sign-in, /dashboard, /driver and /supplier
infra/                 Compose files, Dockerfiles and map data scripts
docs/                  Design notes, demo script, security, deploy guides and the test report
start_local.*          Start the whole app; stop_local.bat and status_local.bat go with it
```

## Origin and credits

This repository continues from [Dracula-5/SafePassage](https://github.com/Dracula-5/SafePassage) and keeps its commit history, which records who wrote what. The milestone reports and build notes left out here can be read there.

No licence file has been chosen for this code. Without one, default copyright applies.

Data: map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors (ODbL), downloaded from Geofabrik; alerts from NDMA SACHET and GDACS; weather from [Open-Meteo](https://open-meteo.com/) (CC BY 4.0); ration stock from AePDS; fire data from NASA FIRMS. Each source keeps its own terms.
