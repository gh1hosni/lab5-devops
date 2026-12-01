# Lab 5 — Orchestrated deployment of a 3-tier app

Task-list app: React (Vite) + Flask + PostgreSQL, on Kubernetes (Minikube) with GitHub Actions CI/CD.
Docker Hub user: `hosni01`. Deploy via a self-hosted GitHub runner.

## Phase 1 — Run the tests locally
```
cd backend  && pip install -r requirements.txt && python -m pytest -q     # 9 passed
cd frontend && npm install && npm test                                    # 2 passed
```
Screenshot placeholder: test results.

## Probes: `/api/live` vs `/api/health`
- `GET /api/live` → always 200 while the process runs, never touches the DB. Used for the **livenessProbe**.
- `GET /api/health` → 200 only if Postgres is reachable, else 503. Used for the **readinessProbe**.

Why two: if Postgres goes down, restarting backend pods would not fix anything. With readiness failing,
Kubernetes just removes the pods from the Service endpoints (no traffic to broken pods); they come back
automatically when the DB returns. Liveness only restarts a pod that is truly stuck/dead.

## Phase 2 — Containers (docker compose)
```
docker compose up --build -d
docker compose ps
docker compose logs backend
```
Open http://localhost:8080. Stop with `docker compose down` (add `-v` to wipe the DB volume).
Screenshot placeholder: app in browser, `docker compose ps`.

## Phase 3 — Kubernetes (Minikube)
Build images inside Minikube's Docker (PowerShell):
```
& minikube -p minikube docker-env --shell powershell | Invoke-Expression
docker build -t hosni01/lab5-backend:latest ./backend
docker build -t hosni01/lab5-frontend:latest ./frontend
```
Deploy and check:
```
kubectl apply -f k8s/
kubectl get pods -w
kubectl get svc,pvc
minikube service frontend
```
Launch order: Kubernetes starts all pods at once. The backend retries the DB connection in a background thread (so it can answer `/api/live` at once and is not killed while waiting), and its readiness
probe only passes once Postgres answers, so traffic only reaches ready pods.
Screenshot placeholder: `kubectl get pods`, `kubectl get svc,pvc`, app in browser.

### Startup order: three layers (why)
1. **initContainer `wait-for-postgres`** (`pg_isready -h postgres`) — backend containers don't start until the DB answers. This is the explicit "launch order" guard.
2. **DB init retries forever** in a background thread, with backoff (2s → capped at 15s). It never gives up: if it stopped after N tries the pod would stay *live* but never *ready* and nothing would ever restart it. Retrying forever means a DB that comes back late (or after an outage) is always picked up.
3. **readinessProbe `/api/health`** returns 503 until the init succeeded and the DB answers, so no traffic reaches a pod that can't serve.

## Phase 4 — CI/CD (GitHub Actions + self-hosted runner)
Workflow: `.github/workflows/ci-cd.yml`
- `test` (ubuntu-latest): pytest + vitest. Runs on push and on pull requests.
- `build-push` (ubuntu-latest, push to main only): builds both images, pushes `hosni01/lab5-*:<short-sha>` and `:latest`.
- `deploy` (**self-hosted**, push to main only, never on PRs): pins images to the SHA, `kubectl apply -f k8s/`,
  `kubectl set image`, `kubectl rollout status`.

Why self-hosted: GitHub's runners cannot reach a Minikube cluster on a laptop; the runner on this machine uses the local kubeconfig.
Why the deploy is blocked on PRs: a self-hosted runner executes code on your machine, so only trusted pushes to `main` may use it.
Requirements: Minikube must be running when you push; the Docker Hub repos must be public (or add an imagePullSecret).
Screenshot placeholders: Actions run (3 green jobs), Docker Hub tags, `kubectl get pods` with new SHA.

### Zero-downtime shutdown (preStop)
When a pod is deleted (rolling update, scale-down, rollback) Kubernetes sends SIGTERM and removes the pod from the Service endpoints
*at the same time*; the removal takes a moment to reach kube-proxy/nginx. Without a pause, a few requests hit a pod that already stopped
listening. `lifecycle.preStop: sleep 5` keeps the pod serving during that window, then SIGTERM is delivered (grace period 30s).
Measured with the demo's 0.5s `/api/health` loop: errors appeared during rollback/scale-down before this was added.

## Demo (Phase 5)
`.\demo.ps1` walks through access, scaling, self-healing, rolling update (with a 0.5s `/api/health` loop in a second window),
`rollout history` / `rollout undo`, then rolls forward so the cluster matches git again.
- Default: the **real CI/CD path** - bump the version default in `backend/app.py`, commit, push; Actions builds a new SHA-tagged image and the self-hosted runner rolls it out.
- `-Quick`: fallback without internet (`kubectl set env`, no new image).
- `-NoPause`: rehearsal mode.
The backend version comes from the image (`APP_VERSION` default in code), so a new image really is a new version.
