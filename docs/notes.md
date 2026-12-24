# Things that cost time to learn

For whoever changes ReliefRoute next.

## Live sources

- **Never burst SACHET polygon downloads.** It blocks the IP with 403s for hours. The poller is throttled and falls back to area names.
- **SACHET's feed address is not always RSS.** On 2026-12-23 it answered with an HTML listing. Alert ids are read from either form, and each alert still comes from its official CAP file.
- **AePDS responses are about 50 MB** and can take minutes, one commodity at a time, every 6 hours. About 36 offices are skipped and logged by name.
- **Auto-plans need a settlement.** An alert gets a plan only once it is active and covers a place in `v_places`, and it waits while facilities are loading. Drills always get one.

## Planning

- **Valhalla limits that matter:** 400 km per matrix pair, 2,500 pairs, 20 locations per route. `infra/valhalla/raise_limits.py` must run after a first build, or real hazard polygons are rejected. `start_local` does this.
- **Forecast rain cells are about 3,000 km² and are not road closures.** Only the road-blocking rule in `backend/app/routing/repository.py` decides what blocks a route. A real zone over 5,000 km², such as a cyclone swath, is a warning too: a route may cross it, but a person decides.
- **The solver sees only the nearest 12 vehicles** (`PLANNER_MAX_VEHICLES`), fewer if there are many sites. Vehicles and sites together must stay under Valhalla's 2,500 matrix pairs, or the plan fails as "routing service unavailable".
- **Orders are cut to fit most of the fleet** (`planner.part_size_kg`). Sized for the largest truck, a part fits only that truck and goods go unserved.
- **A truck with a real person goes first.** The solver pays 6 hours to start a fully simulated one. A driver who accepted a duty officer's request for that place goes before everyone.
- **Evacuations** are ordinary plans and routes with `routes.kind = 'evacuation'`. The way out avoids every active zone, not only closures.
- **Draw drills over a town with a census tag,** or the plan correctly stops at "no census population". Tenali and Vijayawada work. Coverage is about 2.7% of settlements.
- **Gemini:** models get retired or overloaded often. The fallback chain handles this; `LLM_MODEL` pins one. Every test drill uses free quota, and several in a row bring HTTP 429.

## Web app and tests

- **MapLibre's worker is copied to `frontend/public/maplibre` on `npm install`.** Don't remove that step.
- **Map tiles come through `frontend/src/app/tiles`,** not straight from the browser. OpenStreetMap answers 403 to a browser that hides its Referer.
- **Next keeps the page you left mounted but hidden,** so a test can find two of the same field. Use `locator("visible=true")`.
- **Simulated vehicles** are always named `TEST-SIM-GPS`. `backend/tests/tools/sim_driver.py` drives one for a test; above about 500 m/s it jumps past the 300 m arrival circle and never reaches a stop.
- **Valhalla builds slowly through a Windows folder mount** (about 35 minutes). `start_local` keeps the tiles in a Docker volume, where they take a few minutes.

## Changing shared files

- `contracts/` holds the database baseline, events and REST contract. Changes are written up in `contracts/requests/`.
- `backend/requirements/constraints.txt` pins every Python version for the images and CI. Refresh it when a dependency changes.
