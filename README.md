# Lab 5 — Orchestrated deployment of a 3-tier app

Task-list app (list / add / toggle / delete) used as a vehicle for a DevOps chain:
**React (Vite) + Flask + PostgreSQL**, containerised with Docker, orchestrated by **Kubernetes (Minikube)**,
built and deployed by **GitHub Actions** (self-hosted runner), images on **Docker Hub** (`hosni01`).

## 1. Architecture

```mermaid
flowchart LR
  dev([Developer]) -- git push main --> gh[GitHub repo]

  subgraph ci [GitHub Actions]
    direction TB
    t[test<br/>pytest + vitest] --> b[build-push<br/>images tagged SHA + latest]
    b --> d[deploy<br/>self-hosted runner]
  end
  gh --> t
  b -- push --> hub[(Docker Hub<br/>hosni01/lab5-*)]

  subgraph k8s [Minikube cluster]
    direction LR
    fsvc{{Service frontend<br/>NodePort 30080}} --> fe[frontend pods x2<br/>nginx + React]
    fe -- "/api/ proxy" --> bsvc{{Service backend<br/>ClusterIP 5000}}
    bsvc --> be[backend pods x2<br/>Flask + gunicorn]
    be --> psvc{{Service postgres<br/>ClusterIP 5432}}
    psvc --> pg[postgres pod x1<br/>postgres:15]
    pg --- pvc[(PVC 1Gi)]
    sec[Secret postgres-secret] -.-> be
    sec -.-> pg
  end

  d -- "kubectl apply + set image<br/>(local kubeconfig)" --> k8s
  hub -- image pull --> k8s
  user([Browser]) --> fsvc
```

| Tier | Image | Kubernetes objects | Exposed |
|---|---|---|---|
| Frontend | `hosni01/lab5-frontend:<sha>` (nginx:alpine, multi-stage build) | Deployment (2), Service NodePort 30080 | yes |
| Backend | `hosni01/lab5-backend:<sha>` (python:3.12-slim + gunicorn) | Deployment (2), Service ClusterIP 5000 | no, via nginx only |
| Database | `postgres:15` | Deployment (1, `Recreate`), Service ClusterIP 5432, PVC 1Gi, Secret | no |

Key choices (and why)
- **Same-origin API**: the browser only calls `/api/...`; nginx proxies it to the `backend` Service. No CORS, no API URL baked into the build, identical in docker-compose and Kubernetes.
- **Postgres: 1 replica + `Recreate` + PVC**: a ReadWriteOnce volume cannot be shared by two pods, so the old pod must stop before the new one starts. Data survives pod deletion.
- **Backend/frontend: `RollingUpdate`, `maxUnavailable: 0`, `maxSurge: 1`**: capacity never drops during an update.
- **Credentials in a K8s Secret** (`secretKeyRef`), never hard-coded in Deployments. The values in `k8s/postgres-secret.yaml` and `docker-compose.yml` are dev-only placeholders; Docker Hub credentials live only in GitHub Actions secrets.
- **Images tagged with the git short SHA** (+ `latest`): every deploy is a real, traceable image change and `rollout undo` goes back to a known image.

## 2. Repository layout
```
backend/    app.py (API), db.py (DB layer + retry), tests/, Dockerfile
frontend/   src/ (React), nginx.conf, Dockerfile (multi-stage), vitest tests
k8s/        secret, pvc, 3 deployments, 3 services
.github/workflows/ci-cd.yml
docker-compose.yml   local test before Kubernetes
demo.ps1             guided demo script (Step 5 of the lab)
docs/screenshots/    report screenshots
```

## 3. Setup and commands (Windows / PowerShell)

### 3.1 Tools
Docker Desktop, kubectl, Minikube, git, Node 20+, Python 3.12.
```powershell
docker run --rm hello-world
minikube start --driver=docker
kubectl get nodes            # minikube Ready
```

### 3.2 Tests (no database needed, the DB layer is mocked)
```powershell
cd backend;  pip install -r requirements.txt; python -m pytest -q    # 10 passed
cd ..\frontend; npm ci; npm test                                      # 2 passed
```

### 3.3 Local run with docker compose
```powershell
docker compose up --build -d
docker compose ps                 # postgres healthy, backend + frontend running
curl.exe http://localhost:8080/api/health
docker compose down               # add -v to wipe the DB volume
```
Open http://localhost:8080, add a task, refresh: it persists.

### 3.4 Deploy on Minikube (manual, first time)
This Minikube uses the *containerd* runtime, so `minikube docker-env` does not work. Build on the host and load the images into the cluster:
```powershell
docker build -t hosni01/lab5-backend:latest ./backend
docker build -t hosni01/lab5-frontend:latest ./frontend
minikube image load hosni01/lab5-backend:latest
minikube image load hosni01/lab5-frontend:latest
kubectl apply -f k8s/
kubectl get pods,svc,pvc
minikube service frontend --url      # keep this terminal open, open the URL
```
`imagePullPolicy: IfNotPresent` lets the cluster use the loaded image. If you rebuild with the same tag, run `minikube image rm docker.io/hosni01/lab5-backend:latest` before loading again. After the first pipeline run this step is no longer needed.

### 3.5 CI/CD setup (once)
1. Docker Hub: *Account settings → Personal access tokens → New* with **Read & Write**. Check the repos are **public** (the cluster pulls without credentials).
2. GitHub secrets (never in files):
   ```powershell
   gh secret set DOCKERHUB_USERNAME -R gh1hosni/lab5-devops
   gh secret set DOCKERHUB_TOKEN    -R gh1hosni/lab5-devops
   ```
3. Self-hosted runner, installed in `C:\actions-runner` (download from repo *Settings → Actions → Runners → New self-hosted runner*), then:
   ```powershell
   $t = gh api -X POST repos/gh1hosni/lab5-devops/actions/runners/registration-token --jq .token
   .\config.cmd --url https://github.com/gh1hosni/lab5-devops --token $t --name hosni-laptop --unattended
   .\run.cmd          # keep this window open: status must be Idle on GitHub
   ```
4. `git push origin main` and watch: `gh run watch`.

## 4. CI/CD pipeline (`.github/workflows/ci-cd.yml`)

| Job | Runs on | When | What |
|---|---|---|---|
| `test` | ubuntu-latest | push and pull request | pytest (backend), vitest (frontend) |
| `build-push` | ubuntu-latest | push to `main` only | build both images, push `:<sha>` and `:latest` to Docker Hub |
| `deploy` | **self-hosted** | push to `main` only, never on PR | pin images to the SHA, `kubectl apply -f k8s/`, `kubectl set image`, `kubectl rollout status` |

- **Why a self-hosted runner**: GitHub-hosted runners cannot reach a Minikube cluster on a laptop. The runner on the same machine uses the local kubeconfig.
- **Why `deploy` is blocked on PRs**: a self-hosted runner executes code on this machine, so only trusted pushes to `main` may use it.
- **Why the manifests are pinned to the SHA before `apply`**: otherwise `apply` would first revert the Deployment to `:latest`, then `set image` would roll again (two rollouts).
- `paths-ignore` for `docs/**` and `**.md`: README or screenshot pushes do not rebuild or redeploy.
- Requirements at push time: Minikube running, runner window open, internet.

## 5. Why Kubernetes handles launch order, probes and shutdown the way it does

### 5.1 Startup order (three layers)
Kubernetes starts all pods at once and does not order them, so the backend defends itself:
1. **initContainer `wait-for-postgres`** runs `pg_isready -h postgres` in a loop. The backend container does not start until the database answers.
2. **DB initialisation retries forever** in a background thread, with backoff (2 s growing to 15 s). It never gives up: if it stopped after N tries, the pod would stay *live* but never *ready* and nothing would restart it.
3. **readinessProbe `/api/health`** returns 503 until the init succeeded and the DB answers, so no traffic reaches a pod that cannot serve.

### 5.2 Probes
| Pod | readiness | liveness |
|---|---|---|
| backend | `GET /api/health` (needs DB) | `GET /api/live` (never touches the DB) |
| frontend | `GET /` | `GET /` |
| postgres | `pg_isready` | `pg_isready` |

Why two backend endpoints: if Postgres goes down, restarting the backend would not fix anything. With readiness failing, Kubernetes only removes the pods from the Service endpoints; they come back by themselves when the DB returns. Liveness restarts a pod only when the process itself is stuck. The DB init runs in a background thread precisely so `/api/live` answers immediately while the DB is still starting; blocking at import made liveness fail and pods restart in a loop (found and fixed during Phase 3).

### 5.3 Zero-downtime shutdown (`preStop`)
On deletion (rolling update, scale-down, rollback) Kubernetes sends SIGTERM and removes the pod from the Service endpoints *at the same time*; the removal takes a moment to reach kube-proxy and nginx. Without a pause, a few requests hit a pod that already stopped listening. `lifecycle.preStop: sleep 5` keeps the pod serving during that window (grace period 30 s). Measured with the 0.5 s `/api/health` loop of the demo: errors appeared during rollback and scale-down before this was added, and 0 errors in 275 requests after.

## 6. Demo (Step 5 of the lab): `.\demo.ps1`
Run from the repo root, pauses between steps and prints what to say.
```powershell
.\demo.ps1            # real CI/CD path (needs internet, runner running)
.\demo.ps1 -Quick     # fallback without internet: kubectl set env, no new image
.\demo.ps1 -NoPause   # rehearsal
```
| Step | Commands | Shows |
|---|---|---|
| Access | `minikube service frontend --url` | app reachable through the frontend Service |
| Scaling | `kubectl scale deployment backend --replicas=3`, `kubectl get pods -o wide` | 3 pods, 3 endpoints behind one Service |
| Self-healing | `kubectl delete pod <backend-pod>` | the ReplicaSet recreates it, app stays up |
| Rolling update | bump the version in `backend/app.py`, commit, push; second window runs a 0.5 s `/api/health` loop | CI builds a new SHA image, version changes with **0 errors** |
| History / undo | `kubectl rollout history deployment/backend`, `kubectl rollout undo deployment/backend` | previous revision restored with no downtime |
| Back to git | `rollout undo --to-revision=<new>` | cluster matches git again |

The backend version comes from the image (`APP_VERSION` default in `backend/app.py`), so a new image is a real new version. The health loop calls the frontend Service from a separate `probe` pod, so it keeps working while the frontend pods roll too.
Persistence check: add a task, `kubectl delete pod -l app=postgres`, wait for the new pod, refresh: the task is still there (PVC).

## 7. Screenshots for the report
Save them in `docs/screenshots/` with these names.

| # | File name | What to capture | Command / place |
|---|---|---|---|
| 1 | `01-tools.png` | Docker, kubectl, Minikube, git versions | `docker --version; kubectl version --client; minikube version; git --version` |
| 2 | `02-minikube-nodes.png` | cluster ready | `minikube status; kubectl get nodes` |
| 3 | `03-tests.png` | backend 10 passed, frontend 2 passed | section 3.2 |
| 4 | `04-compose-ps.png` | 3 containers, postgres healthy | `docker compose ps` |
| 5 | `05-app-compose.png` | app in the browser with a task | http://localhost:8080 |
| 6 | `06-k8s-resources.png` | all pods Running 1/1, services, PVC Bound | `kubectl get pods,svc,pvc` |
| 7 | `07-initcontainer.png` | initContainer `Completed`, exit code 0 | `kubectl describe pod <backend-pod>` (Init Containers part) |
| 8 | `08-app-k8s.png` | app through the frontend Service | `minikube service frontend --url` |
| 9 | `09-persistence.png` | task still there after Postgres pod deletion | section 6, last paragraph |
| 10 | `10-secrets-ghactions.png` | the two repository secrets (names only) | GitHub *Settings → Secrets and variables → Actions* |
| 11 | `11-runner-idle.png` | runner `hosni-laptop` Idle / online | GitHub *Settings → Actions → Runners* |
| 12 | `12-actions-green.png` | run with test, build-push, deploy all green | GitHub *Actions* tab |
| 13 | `13-dockerhub-tags.png` | both repos with the SHA tag and `latest`, public | hub.docker.com |
| 14 | `14-pods-sha.png` | pods showing the SHA image | `kubectl get pods -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[0].image` |
| 15 | `15-scale.png` | 3 backend pods | demo step Scaling |
| 16 | `16-self-healing.png` | a pod deleted and its replacement appearing | demo step Self-healing |
| 17 | `17-rolling-loop.png` | health-loop window: v-old switching to v-new, `errors=0` | second demo window |
| 18 | `18-rollout-history-undo.png` | history and undo output | demo step History / undo |
| 19 | `19-workflow-file.png` | the `deploy` job `if:` condition (PR gating) | `.github/workflows/ci-cd.yml` |

Existing files in `docs/screenshots/` are not renamed; rename or replace them to match the table.

## 8. Résumé en français : comment Kubernetes gère le lancement, la mise à l'échelle, le redémarrage et les mises à jour

**Ordre de lancement.** Kubernetes ne garantit aucun ordre : tous les pods démarrent en même temps. Dans ce projet l'ordre est donc obtenu par trois mécanismes complémentaires. Un *initContainer* (`wait-for-postgres`, basé sur `pg_isready`) empêche le conteneur backend de démarrer tant que PostgreSQL ne répond pas. Ensuite, le backend réessaie sa connexion à la base indéfiniment, avec un délai croissant, dans un thread séparé : il répond donc tout de suite à `/api/live` et n'est pas tué pendant l'attente. Enfin, la *readinessProbe* `/api/health` ne réussit que lorsque la base est joignable, donc le Service n'envoie du trafic qu'aux pods réellement prêts.

**Mise à l'échelle.** Un Deployment décrit un nombre de réplicas souhaité ; un ReplicaSet crée ou supprime des pods pour l'atteindre. La commande `kubectl scale deployment backend --replicas=3` suffit. Le Service `backend` répartit les requêtes entre tous les pods prêts. Le backend est sans état, il peut donc être multiplié sans risque. PostgreSQL reste à un seul réplica avec un volume (PVC) car un volume en lecture-écriture ne peut pas être partagé par plusieurs pods.

**Redémarrage automatique.** Si un pod est supprimé ou plante, le ReplicaSet constate que l'état réel (par ex. 2 pods) diffère de l'état souhaité (3) et en recrée un immédiatement, sans intervention. La *livenessProbe* (`/api/live`) redémarre un conteneur bloqué ; la *readinessProbe* retire simplement du Service un pod qui ne peut pas servir (par exemple si la base est indisponible), sans le redémarrer inutilement. Les données de PostgreSQL survivent à la suppression du pod grâce au PVC.

**Mise à jour progressive (rolling update).** Chaque `git push` sur `main` produit de nouvelles images étiquetées avec le SHA du commit, puis le pipeline met à jour les Deployments. Avec `maxSurge: 1` et `maxUnavailable: 0`, Kubernetes crée d'abord un nouveau pod, attend qu'il soit prêt, puis supprime un ancien : la capacité ne baisse jamais. Un délai `preStop` de 5 secondes laisse le temps de retirer le pod ancien des endpoints du Service avant son arrêt, ce qui évite les requêtes perdues (0 erreur mesurée sur 275 requêtes). Chaque version est conservée comme révision : `kubectl rollout history` la liste et `kubectl rollout undo` revient à la version précédente avec la même mécanique, donc sans coupure.

## 9. Troubleshooting notes (what went wrong, and why)
- `minikube docker-env` fails (containerd runtime): use `minikube image load`.
- Backend pods restarted in a loop at first start: DB init blocked gunicorn at import, so liveness failed. Fixed by initialising in a background thread and splitting `/api/live` from `/api/health`.
- `docker/login-action` "unauthorized": wrong or non-Read&Write token stored in the secret. Reset with `gh secret set`.
- A few errors during rollback/scale-down in the health loop: shutdown race, fixed by `preStop` (section 5.3).
- Health-loop errors during the pipeline demo came from the test harness: it exec'd into a frontend pod that the deploy was replacing. Fixed with a dedicated `probe` pod outside any Deployment.
- `kubectl diff` needs a `diff` binary, absent on this Windows machine; compare live and manifest manually.
