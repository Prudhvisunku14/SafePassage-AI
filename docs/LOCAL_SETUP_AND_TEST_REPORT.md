# Local setup and test report

Scope: make SafePassage (ReliefRoute) start on a Windows PC with only Git and Docker Desktop, and publish the result as a clean repository. Started from [Dracula-5/SafePassage](https://github.com/Dracula-5/SafePassage) `main` at `75abf3c`.

## Where the code is

- This repository's `main` holds the improved project. It was updated by an ordinary fast-forward, so earlier history is intact and nothing was force-pushed.
- The previous `main` (`2593ae5`) is kept as the branch `backup/main-before-replacement-2026-12-24`.
- The source repository was not changed.

## Test machine

Windows 11, a 4-core laptop CPU with 16 GB of RAM, Docker Desktop 29 (Compose 5, WSL 2) limited to 4 GB and 4 CPUs. Node and Python were not installed for the app: everything ran in containers.

## Problems found, causes and fixes

### In the project

| # | Problem | Cause | Fix |
|---|---|---|---|
| 1 | Linux scripts fail inside images built from a Windows clone (`set: pipefail: invalid option name`) | Git converted shell and SQL files to CRLF | `.gitattributes` keeps them LF |
| 2 | Env examples disagreed on PostgreSQL and Redis ports | One example was out of date | One developer template, `env/dev.env.example` |
| 3 | The old launcher assumed a prepared machine; success could be reported after a failed command | No checks for Node, a Python environment or env files; exit codes ignored | Replaced by `start_local`, which needs none of them |
| 4 | Migrations could start before the database was ready | No wait; the health check also passed against PostgreSQL's temporary first-run server | Waits for health; the check connects over TCP |
| 5 | Router limits applied before `valhalla.json` existed | Fixed order, no readiness test | The launcher waits for a real route first |
| 6 | A second map build could fail or download everything again | The cached file was checked against today's remote checksum | Checked against its own saved checksum; downloads resume |
| 7 | Migration checksums differed between Windows and Linux checkouts | Line endings changed the hash | Both forms are accepted |
| 8 | `npm audit`: 10 vulnerabilities (1 critical, 9 moderate) | Next.js 16.4.3 | Upgraded to 16.5.3; audit reports 0 |
| 9 | Fixed Docker subnet collides with other projects | A range Docker also hands out automatically | The local stack uses `10.231.57.0/24`, changeable with `EDGE_PREFIX`. The production Compose file still uses `172.30.0.0/24` |
| 10 | Home page scrolls sideways at 375 px | Header 1.4 px too wide | Smaller gaps and brand on narrow screens |
| 11 | Live SACHET alerts were not ingested | On 2026-12-23 the feed address answered with an HTML page instead of RSS | Alert ids are read from either form; each alert still comes from its official CAP file |
| 12 | A source that returned broken XML was never shown as failed | The parse error was not caught | Recorded as a failed poll |
| 13 | The source repository's CI browser job failed on `main` | Outdated or flaky tests, the overflow in problem 10, and a test that needs data CI never loads | Tests repaired; the site search skips, with a reason, when no sites are loaded |
| 14 | `infra/deploy/valhalla.Dockerfile`, used by `render.yaml`, could not build | Its pinned base image has no `valhalla` user | The user is created first |
| 15 | A browser test could not open its plan | The Plans page shows only plans awaiting approval when there are any | The test selects "All" |
| 16 | The drill browser test failed under production rules | Two tests registered the same address | Each has its own |

About the Next.js `SecurityFatalError` in the original request: the 16.4.3 production build completed on this machine. Reading the Next.js source, that error is raised when it detects an AI coding agent in the environment; it was not reproduced by running it. The upgrade was needed for the vulnerabilities either way.

### Found in the new launcher during testing

| Problem | Cause | Fix |
|---|---|---|
| Waited an hour "building the road graph" with the router already running | Windows PowerShell 5.1 put a byte-order mark in front of the piped test request | UTF-8 without the mark while the launcher runs |
| A router that refused the test route was reported only after an hour | Any failed request counted as "still building" | Fails within about a minute, with the router's message |
| Reported "Docker has only 0 GB of memory" when Windows was out of memory | `docker info` itself crashed and its empty answer was read as zero | A failed command is reported as such |
| A `-DataDir` folder rejected for lack of space was used on the next run | Saved before the check | The previous setting is kept |

## What was removed, and why

All of it is still in Git history and in the source repository.

| Removed | Reason |
|---|---|
| `infra/dev/stack.ps1`, `infra/deploy/docker-compose.local.yml` | Replaced by `start_local`. The old script's `present` command, which opened a tunnel to a hosted site, has no replacement |
| `netlify.toml`, `render-free.yaml`, `backend-free.Dockerfile` and their guides | Cut-down duplicates of the Vercel and Render path |
| `env/brain.env.example`, `env/senses.env.example` | Merged into `env/dev.env.example` |
| `docs/gates/`, `docs/MASTER_PROMPT.md`, `HANDOFF.md`, `REMAINING_WORK.md`, the readiness audit and testing checklist | Records of how the project was built, now out of date. Still-useful facts are in [notes.md](notes.md) |
| Unused starter images and README in `frontend/`, `.claude/settings.json` | Unused |

No dependency was removed: each one in `package.json` and the requirement files is used.

## Commands run and results

### Starting, stopping, restarting

| Run | Result |
|---|---|
| First attempts on a new clone | Failed: Docker VM crashes, the router test problem, the subnet collision |
| `start_local.bat` on a new clone with no env files, map data, SafePassage images or volumes | Ready in 585 s: map downloaded (about 560 MB), road graph built in about 3 minutes, migrations applied. Base images and build cache were already present |
| With Docker Desktop not running | The launcher started it; ready in 107 s |
| Again over a running stack | 20 s, same containers, no new migrations |
| `stop_local.bat`, then start | 49 s, no download or rebuild, the test account still signed in |
| `status_local.bat` | Every service healthy, with a 40 km test route (Vijayawada to Guntur) |
| `-Demo`, then `-DemoOff` | The demo fleet starts and is removed |
| `APP_ENV=production` | New accounts need approval; HSTS header sent |
| `-DataDir` to a folder with a space | Ready, cached download reused |

`/`, `/signup` and `/driver` returned 200; `/health` returned 200 with PostgreSQL and Redis `ok`; `/api/status` answered through the web address. Only `127.0.0.1:3000` is published. No generated secret appeared in launcher or container logs.

### Failure handling

| Case | Result |
|---|---|
| Port 3000 taken | Stops and names the program |
| `-DataDir` on a full drive | Stops, states the free space, keeps the previous setting |
| A migration fails | Stops at migrations, names the file, reports "NOT ready" |
| Redis stopped | `status_local.bat` exits 1 and shows what is failing |

### Backend

In the backend image, against throwaway PostGIS and Redis containers and the built router:

| Command | Result |
|---|---|
| `pip install -c backend/requirements/constraints.txt ...` | Passed |
| `python contracts/tools/audit_runtime.py` | 0 findings |
| `pip-audit -r backend/requirements/constraints.txt` | Fails: advisories in `orjson` and `pillow` |
| `python -m pytest -q -rs` | **612 passed, 2 failed, 2 skipped** |
| Migrations applied twice, then with CRLF files | 16 applied, then none; an edited file is rejected |

- **Failed:** `test_live_hazard_through_full_routing_pipeline` and `test_matrix_respects_exclusions`. Each needs a live SACHET alert inside the Andhra Pradesh road graph, and none was listed.
- **Skipped:** `test_real_route_avoids_real_hazard` (same reason) and `test_offline_queue` (no Node in the Python image; the same test file passed under Node).

### Frontend and repository checks

`npm ci`, `next typegen`, `tsc --noEmit`, `eslint src`, `npm run build`: passed. `node --test tests/queue.test.mjs`: 6 of 6. `npm audit`: 0 vulnerabilities. The production Compose file is valid when filled in and refuses to run with a secret missing. `gitleaks` on the whole history: no leaks.

### Fresh clone from GitHub

This repository (`8173bbe`) was cloned without credentials into a new folder whose path has a space. The SafePassage images and router volume were removed first; base images and build cache were present; there were no env files or map data.

| Check | Result |
|---|---|
| `.\start_local.bat`, no options | Exit 0, ready in 628 s; the browser opened on the app and was polling the API |
| `/`, `/signup`, `/signin`, `/driver`, `/supplier`, `/health`, `/api/status` | All 200; `/health` reports PostgreSQL and Redis `ok` |
| Published ports | Only `127.0.0.1:3000` |
| `.\status_local.bat` | Every service healthy; test route 40.305 km |
| Data | Facilities, stock and alerts loaded in about 3 minutes; 869 MB in the data folder |
| `git status` | Clean: nothing generated is picked up by Git |

The commits after `8173bbe` change browser tests, `valhalla.Dockerfile` and documentation. The clone was then pulled to `68d4d0b` and started again: ready in 107 s with every service healthy, 6 of 6 sources on time.

### Browser tests (`npx playwright test`) on that clone

| Set | Result |
|---|---|
| Development mode, routing on | 28 passed, 0 failed, 14 skipped (they need production mode, demo mode or a mail server) |
| Production mode (approval gate), `app.spec.ts` | 9 passed, 1 skipped (email), after fix 16 |
| Demo mode, `presentation.spec.ts` | 9 passed, 1 failed, after fix 15. The failure expects an AI assessment and needs a Gemini key |
| Sign-up confirmation and password reset, with a local Mailpit | 1 passed. No real email was sent |

The demo tests need a severe alert inside the road map. None was listed that day, so a labelled drill was published over Vijayawada first. The sign-up rate limit counters of this test installation were cleared between runs.

### The router image

`infra/deploy/valhalla.Dockerfile` builds from scratch, including its map download. Its router, running as the `valhalla` user, built its tiles in about 4 minutes and returned a 40.3 km truck route from Vijayawada to Guntur. It was not run on Render.

## Not run, and remaining limitations

- **GitHub Actions has never run in this repository**, although it is enabled. CI's checks were run by hand instead. Look at the Actions tab before relying on it.
- **Connected hosting will report failures.** A Vercel project fails to build until `API_ORIGIN` is set to a running backend. A Render service set to build `./Dockerfile` from the root fails because there is no such file; `render.yaml` describes the intended services.
- **A PC that is nearly out of memory** can fail at "Starting PostgreSQL and Redis" with `unknown shorthand flag: 'p'`, because Docker's `compose` command does not load. This happened once here, with under 1 GB left. Close programs and run again.
- **Python advisories with no fix.** `orjson` 3.13.0 and `pillow` 13.0.0 are the newest releases. The project code imports neither directly.
- **SACHET is outside our control.** If the feed changes again, the source shows as failed and no alerts are invented.
- **Without a Gemini key** the app uses its labelled rule-based fallback.
- **A new database takes about 10 minutes to fill** from live sources; a drill run before then can report no safe relief point.
- **Not executed:** `start_local.sh` (syntax check only), native development outside Docker, any hosted deployment, and real SMS, WhatsApp or email.
- **Not measured:** first-run time and download size on a PC with no cached Docker images.
- **No licence file** has been chosen.

## Install and run

```powershell
git clone https://github.com/Prudhvisunku14/SafePassage-AI.git
cd SafePassage-AI
.\start_local.bat
```

Docker Desktop must be installed. [README.md](../README.md) covers requirements, the Gemini key, a different map-data folder (`-DataDir`), demo mode (`-Demo`), stop, status and troubleshooting.
