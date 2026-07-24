# 08 — GitHub Actions CI/CD

Three workflows:

| File | Trigger | What it does |
|---|---|---|
| [.github/workflows/backend.yml](../.github/workflows/backend.yml)  | push to `main` under `backend/**`  | Build, test, docker build/push to ACR, kubectl apply |
| [.github/workflows/frontend.yml](../.github/workflows/frontend.yml) | push to `main` under `frontend/**` | Build, test, docker build/push to ACR, kubectl apply |
| [.github/workflows/infra.yml](../.github/workflows/infra.yml)       | push to `main` under `infra/**`    | Bicep what‑if + deploy |

## Federated OIDC auth (no secrets in GitHub)

The Bicep template creates:

- User‑assigned Managed Identity `mi-gh-<prefix>-dev`
- Role assignments: `AcrPush` (ACR), `Azure Kubernetes Service Cluster User` + `Azure Kubernetes Service RBAC Admin` (AKS), `Contributor` on the RG (for `infra.yml`)
- **Federated identity credential** trusting `repo:<githubOrg>/<githubRepo>:ref:refs/heads/main`

## Required GitHub repo secrets / variables

Set these under **Settings → Secrets and variables → Actions**:

**Repository variables (non‑secret):**

- `AZURE_CLIENT_ID` — client ID of `mi-gh-<prefix>-dev`
- `AZURE_TENANT_ID`
- `AZURE_SUBSCRIPTION_ID`
- `AZURE_RG` — e.g. `rg-reptsdev-dev`
- `ACR_NAME` — e.g. `acrreptsdev`
- `AKS_NAME` — e.g. `aks-reptsdev-dev`
- `AKS_NAMESPACE` — `reports`
- `IMAGE_REPO_BACKEND` — `reports/backend`
- `IMAGE_REPO_FRONTEND` — `reports/frontend`

**Environment (`production`) protection rules:** require manual approval before deploying.

## What each pipeline does (summary)

### backend.yml

1. Checkout, setup Node 20, `npm ci`, `npm run lint`, `npm test`
2. `az login` via OIDC
3. `az acr login`, `docker build`, `docker push` to `${{ vars.ACR_NAME }}.azurecr.io/${{ vars.IMAGE_REPO_BACKEND }}:${{ github.sha }}`
4. `az aks get-credentials`
5. `kubectl set image deploy/backend backend=<img>` + `kubectl rollout status`

### frontend.yml

Same as backend, but:

- Runs `npm run build` producing a Vite bundle
- Docker image is nginx‑based ([frontend/Dockerfile](../frontend/Dockerfile))
- Uses build args to bake `VITE_API_BASE_URL` and `VITE_OIDC_*` for the environment

### infra.yml

1. `az login` via OIDC
2. `az deployment sub what-if` (blocking, requires manual approval to apply)
3. On approval → `az deployment sub create`

## Rollback

```powershell
kubectl -n reports rollout undo deployment/backend
kubectl -n reports rollout undo deployment/frontend
```

Or redeploy a specific tag:

```powershell
kubectl -n reports set image deploy/backend backend=<acr>.azurecr.io/reports/backend:<sha>
```
