# CLAUDE.md — Lab 5: Orchestrated deployment of a 3-tier app (DevOps mini-project)

## What we are building
A small **3-tier app** deployed on **Kubernetes (Minikube)** with a **GitHub Actions CI/CD** pipeline.
The lab statement (`lab5.docx`, in French) is in the repo root — read it first.

- **Frontend**: React (Vite), served by nginx in its container
- **Backend**: Python Flask REST API (gunicorn in the container)
- **Database**: PostgreSQL, official image `postgres:15`
- **Orchestration**: Kubernetes manifests applied with `kubectl apply -f`
- **CI/CD**: GitHub Actions → tests → build & push to Docker Hub → deploy to the cluster

The app itself is deliberately tiny: a **task list** (list / add / toggle done / delete).
The grade is about the DevOps chain, not the features. Do not add features I didn't ask for.

## How I want you to work
- Work **one phase at a time** (phases below). At the end of a phase: summarize what you made,
  give me the exact commands to verify it, and **stop and wait** for me to confirm before the next phase.
- Explain *why* for every K8s / Docker / CI choice in 1–2 lines — I have to defend this project orally.
- Prefer simple, standard, readable configs over clever ones. No Helm, no Kustomize, no Terraform.
- Never put real secrets in files. Use K8s Secrets and GitHub Actions secrets.
- If a command needs my machine (Docker, Minikube, kubectl, Docker Hub login), tell me to run it
  and paste the output back, rather than guessing the result.
- After each phase, update `README.md` (setup steps, commands, screenshots placeholders for the report).

## Target repo layout
```
lab5-devops/
├── backend/
│   ├── app.py              # Flask API: /api/health, /api/tasks (GET, POST), /api/tasks/<id> (PATCH, DELETE)
│   ├── db.py               # psycopg connection, table creation at startup, retry until Postgres is ready
│   ├── requirements.txt
│   ├── tests/test_app.py   # pytest; unit tests must NOT need a real Postgres (mock the DB layer)
│   └── Dockerfile
├── frontend/
│   ├── src/ ...            # Vite + React, calls relative URL /api/...
│   ├── nginx.conf          # serves the build AND proxies /api/ -> http://backend:5000
│   ├── tests (vitest, 1–2 simple tests)
│   └── Dockerfile          # multi-stage: node build -> nginx:alpine
├── k8s/
│   ├── postgres-secret.yaml
│   ├── postgres-pvc.yaml
│   ├── postgres-deployment.yaml
│   ├── postgres-service.yaml      # ClusterIP, name: postgres
│   ├── backend-deployment.yaml
│   ├── backend-service.yaml       # ClusterIP, name: backend, port 5000
│   ├── frontend-deployment.yaml
│   └── frontend-service.yaml      # NodePort (e.g. 30080)
├── .github/workflows/ci-cd.yml
├── docker-compose.yml       # optional, for quick local testing before K8s
└── README.md
```

## Key technical decisions (keep these unless I say otherwise)
1. **No CORS / no build-time API URL**: the frontend calls `/api/...`; nginx in the frontend pod
   proxies `/api/` to the `backend` Service. Works the same in docker-compose and K8s.
2. **Config via env vars**: backend reads `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`.
   In K8s, user/password come from `postgres-secret` (`secretKeyRef`), host is `postgres`.
3. **Startup order**: K8s doesn't guarantee order, so the backend **retries the DB connection**
   (and readinessProbe on `/api/health` only passes once the DB is reachable). Explain this in the README —
   it's the honest answer to the lab's "ordre de lancement".
4. **Probes everywhere**: readiness + liveness on backend (`/api/health`) and frontend (`/`);
   `pg_isready` exec probe on Postgres. Set small resource requests/limits.
5. **Postgres persistence**: a PVC (Minikube's default StorageClass), `replicas: 1`, strategy `Recreate`.
6. **Rolling update**: backend & frontend use `strategy: RollingUpdate` (maxUnavailable 0, maxSurge 1).
   Images are tagged with the **git short SHA** (plus `latest`) so each deploy is a real image change.
7. **Images**: `<DOCKERHUB_USER>/lab5-backend` and `<DOCKERHUB_USER>/lab5-frontend`.
   For local-only testing, build inside Minikube (`eval $(minikube docker-env)`, or `minikube image load`)
   with `imagePullPolicy: IfNotPresent`.

## The CI/CD deploy problem (important)
GitHub-hosted runners **cannot reach a Minikube cluster on my laptop**. Use this plan:
- **Main approach**: a **self-hosted GitHub Actions runner** installed on my machine (same machine as Minikube).
  The `deploy` job runs with `runs-on: self-hosted` and uses my local kubeconfig.
- **Fallback** (if the self-hosted runner is a problem): in the `deploy` job, start a throwaway cluster
  inside the runner (`medyagh/setup-minikube` or `helm/kind-action`), `kubectl apply -f k8s/`,
  wait for rollout, and curl the app — this proves the pipeline deploys, even though the cluster is ephemeral.
Ask me which one before writing the deploy job.

Workflow `ci-cd.yml` — on push to `main` (and on pull_request: tests only):
1. `test` job: pytest for backend, vitest for frontend
2. `build-push` job (needs test, only on push to main): docker/login-action with
   secrets `DOCKERHUB_USERNAME` + `DOCKERHUB_TOKEN`, build & push both images tagged `${SHA}` and `latest`
3. `deploy` job (needs build-push): `kubectl apply -f k8s/`, then
   `kubectl set image deployment/backend backend=...:${SHA}` (same for frontend),
   then `kubectl rollout status` for both

## Phases
- **Phase 0 — Check tools**: give me the commands to verify Docker, kubectl, Minikube, git, and start Minikube.
- **Phase 1 — App code**: backend (Flask + tests), frontend (React + tests). Run tests locally.
- **Phase 2 — Containers**: both Dockerfiles, `.dockerignore`, `docker-compose.yml`; verify the full app works with compose.
- **Phase 3 — Kubernetes**: all manifests in `k8s/`; deploy on Minikube; open with `minikube service frontend`.
- **Phase 4 — CI/CD**: Docker Hub + GitHub secrets setup instructions, workflow file, (self-hosted runner setup if chosen).
- **Phase 5 — Verification (Étape 5)**: a script/checklist for the demo:
  - access via NodePort: `minikube service frontend --url`
  - scaling: `kubectl scale deployment backend --replicas=3` + `kubectl get pods -o wide`
  - self-healing: `kubectl delete pod <backend-pod>` and watch it come back
  - rolling update: change a visible thing (e.g. version string in `/api/health`), push, watch
    `kubectl rollout status deployment/backend`; show `kubectl rollout history` and `kubectl rollout undo`
- **Phase 6 — Report material**: README with architecture diagram (Mermaid), commands, and a list of
  screenshots I need to take for the report.

## Definition of done
- `git push` to `main` → tests pass → images on Docker Hub with the commit SHA → cluster updated automatically
- App reachable in the browser through the frontend Service; tasks survive a Postgres pod restart (PVC)
- Scaling, self-healing and rolling update demonstrated with commands in the README
