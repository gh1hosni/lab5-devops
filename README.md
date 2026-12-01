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
