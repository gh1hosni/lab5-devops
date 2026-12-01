# Lab 5 — Orchestrated deployment of a 3-tier app

Task-list app: React (Vite) + Flask + PostgreSQL, on Kubernetes (Minikube) with GitHub Actions CI/CD.
Docker Hub user: `hosni01`. Deploy via a self-hosted GitHub runner.

## Phase 1 — Run the tests locally
```
cd backend  && pip install -r requirements.txt && python -m pytest -q     # 9 passed
cd frontend && npm install && npm test                                    # 2 passed
```
Screenshot placeholder: test results.
