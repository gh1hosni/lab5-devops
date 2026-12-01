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
