# Web app on Vercel, backend on Render

The web app never calls the API at a second address. It sends `/api/*`, `/portal/api/*`, `/portal/whatsapp` and `/health` to itself, and Next forwards them to `API_ORIGIN`. That keeps the sign-in cookie first-party and the content security policy at `connect-src 'self'`, so the backend needs no CORS settings.

A Vercel build stops with a clear message when `API_ORIGIN` is missing, and the app says "This site is not connected to its API server" instead of a bare 404.

## 1. Deploy the backend on Render

`render.yaml` describes the whole system: API, ingestion and planning workers, Valhalla router, database, Redis and the simulated fleet. **It uses paid plans: check Render's prices first.**

1. In `render.yaml`, set `PUBLIC_URL` to your web app's address. If you don't want the simulated fleet, set `DEMO_FLEET` to `false` and delete the `reliefroute-fleet` service.
2. In Render, go to **New > Blueprint** and pick this repository. It deploys from `main`.
3. Apply it, then wait until the API is live. `https://<api-service>.onrender.com/health` must answer `{"status":"ok","checks":{"postgres":"ok","redis":"ok"}}`.
4. Copy the API's address from its Render page: `https://reliefroute-api.onrender.com`, unless Render added a suffix because the name was taken.
5. Set `GEMINI_API_KEY` on `reliefroute-brain` and, for fire alerts, `FIRMS_MAP_KEY` on `reliefroute-ingestion` in the Render dashboard.

## 2. Point Vercel at it

1. In the Vercel project, set **Settings > General > Root Directory** to `frontend`.
2. In **Settings > Environment Variables**, add these to both **Production** and **Preview**:
   - `API_ORIGIN`: the address from step 1.4, starting with `https://`, with no trailing slash and no path.
   - `NEXT_PUBLIC_REGION_BBOX`: `76.6,12.5,84.9,20.1`

   Do not use a `NEXT_PUBLIC_` prefix for `API_ORIGIN`: only the server reads it.
3. Redeploy from **Deployments > ... > Redeploy**. The forwarding rules are fixed at build time, so saving the variable alone changes nothing.

## 3. Check it

- `https://<your-site>/health` returns the same JSON as the API's own `/health`.
- `https://<your-site>/api/status` returns JSON, not a 404 page.
- Sign up at `/signup` as a duty officer. In production a new duty officer waits for approval, so approve the first one with the operator token from Render's `reliefroute-shared` environment group. Never put it in Vercel or in git.

  ```sh
  API=https://reliefroute-api.onrender.com   # your API address
  curl -s "$API/api/accounts" -H "X-Operator-Token: $OPERATOR_TOKEN"            # find your account's id
  curl -s -X POST "$API/api/accounts/<id>/approve" -H "X-Operator-Token: $OPERATOR_TOKEN"
  ```

  From then on, approved duty officers approve everyone else on **Team & Access**.

## When something is wrong

| What you see | Cause | Fix |
| --- | --- | --- |
| The Vercel build fails with "API_ORIGIN is not set" | The variable is missing for that environment | Add it to Production and Preview, then redeploy |
| "This site is not connected to its API server (404)" | The deployment was built before `API_ORIGIN` was set | Redeploy |
| "The API server is not answering (502/503/504)" | The API is still starting, or the address is wrong | Wait a minute and retry. Check the API's `/health` directly |
| Signing up works, but signing in says the account is pending approval | Production keeps new duty officers and drivers waiting | Approve the first one with the operator token, as above |
| "Live updates interrupted" now and then | A proxy along the way closed the long-lived event stream | Nothing to do: the stream reconnects by itself |
| Email links point to the wrong site | `PUBLIC_URL` on Render differs from the web app's address | Set `PUBLIC_URL` to the web app's address |

For one machine with Docker, see [deploy.md](deploy.md).
