# Reports Application — End‑to‑End Scaffold

An end‑to‑end sample application that demonstrates:

- React (Vite + TS) UI with left menu (**Compensation Report**, **Instructions**)
- Node.js (Express + TS) backend API
- Azure SQL DB for report data
- Azure Blob Storage for instruction PDFs
- FusionAuth (OIDC) for identity, MailCatcher for outbound email
- Azure Kubernetes Service (AKS) hosting UI + API pods
- Azure Container Registry (ACR) for images
- Azure Key Vault (AKV) for secrets (CSI driver)
- Azure API Management (APIM) fronting the Node API
- Azure Front Door + WAF as the public edge
- Azure Load Balancer (internal, in front of ingress)
- GitHub Actions CI/CD to build → push → deploy to AKS
- Bicep IaC for all Azure resources

## Repository layout

```
frontend/            React UI (Vite + TS + FusionAuth OIDC)
backend/             Node.js REST API (Express + TS + mssql + @azure/storage-blob)
database/            DDL + DML for Azure SQL
infra/bicep/         Bicep templates for all Azure resources
k8s/                 Kubernetes manifests (Deployments, Services, Ingress, CSI SecretProvider)
apim/                APIM policies + OpenAPI import spec
.github/workflows/   GitHub Actions pipelines
docs/                Step-by-step setup & operations guides
```

## Read the docs in this order

1. [docs/01-architecture.md](docs/01-architecture.md)
2. [docs/02-azure-provisioning.md](docs/02-azure-provisioning.md)
3. [docs/03-networking-dns.md](docs/03-networking-dns.md)
4. [docs/04-aks-setup.md](docs/04-aks-setup.md)
5. [docs/05-apim-setup.md](docs/05-apim-setup.md)
6. [docs/06-front-door-waf.md](docs/06-front-door-waf.md)
7. [docs/07-fusionauth-mailcatcher.md](docs/07-fusionauth-mailcatcher.md)
8. [docs/08-github-actions.md](docs/08-github-actions.md)
9. [docs/09-local-dev.md](docs/09-local-dev.md)
10. [docs/10-operations-runbook.md](docs/10-operations-runbook.md)

> **Going to production?** Follow the single-page runbook: [docs/11-production-deployment.md](docs/11-production-deployment.md).

## Quick start (local dev)

```powershell
# 1. Provision Azure resources (see docs/02)
az deployment sub create --location eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters infra/bicep/parameters.dev.json

# 2. Apply DB schema + seed (see docs/02)
sqlcmd -S <server>.database.windows.net -d reportsdb -U <admin> -P <pwd> `
  -i database/ddl/01_create_compensation.sql
sqlcmd -S <server>.database.windows.net -d reportsdb -U <admin> -P <pwd> `
  -i database/dml/02_seed_compensation.sql

# 3. Backend
cd backend; npm install; npm run dev

# 4. Frontend (new terminal)
cd frontend; npm install; npm run dev
```
