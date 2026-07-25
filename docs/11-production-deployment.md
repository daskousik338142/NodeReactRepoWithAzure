# 11 — Production Deployment Runbook

> **Scope.** Take the Reports application from an empty Azure subscription to a live, monitored, backed-up, CI/CD-driven production URL. Every command runs from the **repo root** in **PowerShell 7+**.
>
> **Audience.** A platform engineer who has never seen this repo before but is comfortable with Azure, Kubernetes, and Git.
>
> **Expected wall-clock time.** ~3 hours the first time, ~30 minutes for subsequent environments.
>
> **⚠️ Free / Trial Azure account users — read [Section 1.5](#15-deploying-on-an-azure-freetrial-subscription) first.** The full architecture described here costs roughly **$2,000/month** and will burn the $200 free credit in about **3 days**. That section gives you a "learning-scale" deployment path that fits inside the free credit, and a set of cleanup rules so nothing surprises you on the bill.

---

## Table of contents

0. [Architecture at a glance](#0--architecture-at-a-glance)
1. [Pre-flight](#1--pre-flight)
   - [1.5 Deploying on an Azure Free/Trial subscription](#15-deploying-on-an-azure-freetrial-subscription)
2. [Log in and prepare the subscription](#2--log-in-and-prepare-the-subscription)
3. [Edit production parameters](#3--edit-production-parameters)
4. [Deploy Azure infrastructure with Bicep](#4--deploy-azure-infrastructure-with-bicep)
5. [Capture and export deployment outputs](#5--capture-and-export-deployment-outputs)
6. [Seed the database](#6--seed-the-database)
7. [Upload sample instruction PDFs](#7--upload-sample-instruction-pdfs)
8. [Wire up GitHub Actions](#8--wire-up-github-actions-oidc-secrets-environments)
9. [Bootstrap the AKS cluster](#9--bootstrap-the-aks-cluster)
10. [Render and apply the Kubernetes prod overlay](#10--render-and-apply-the-kubernetes-prod-overlay)
11. [Configure API Management](#11--configure-api-management)
12. [Approve Front Door → AKS PLS](#12--approve-the-front-door--aks-private-link-service)
13. [Custom domain, DNS, and TLS](#13--custom-domain-dns-and-tls)
14. [Configure FusionAuth](#14--configure-fusionauth)
15. [Trigger CI/CD end-to-end](#15--trigger-cicd-end-to-end)
16. [Verification checklist](#16--verification-checklist)
17. [Monitoring, alerting, and dashboards](#17--monitoring-alerting-and-dashboards)
18. [Backup and disaster recovery](#18--backup-and-disaster-recovery)
19. [Rollback and hotfix procedures](#19--rollback-and-hotfix-procedures)
20. [Break-glass access](#20--break-glass-access)
21. [Post-launch hardening](#21--post-launch-hardening)
22. [Day-2 operations cadence](#22--day-2-operations-cadence)
23. [Decommissioning](#23--decommissioning)
24. [Troubleshooting appendix](#24--troubleshooting-appendix)

---

## 0 — Architecture at a glance

> **What this section shows.** The high-level request path from a user's browser down to the database, plus the sidecars (identity, secrets, CI/CD, logs).
>
> **Why you need it.** Every later step provisions one of the boxes in this picture. Keeping the diagram in your head makes each step obvious rather than "yet another command."

```
Browser
  │  HTTPS (TLS 1.2+, custom domain)
  ▼
Azure Front Door Premium  ─── WAF (Prevention, OWASP CRS 2.1 + Bot Manager 1.0)
  │  Private Link
  ▼
API Management (StandardV2, VNET-integrated)  ─── validate-jwt (FusionAuth OIDC)
  │  HTTP (in-VNET)
  ▼
NGINX Ingress (internal LB + PLS)  →  Backend Deployment  →  Azure SQL (Private Endpoint)
                                       │                    │
                                       │                    └─► Managed Identity (AAD auth, no passwords)
                                       └──►  Frontend Deployment (static bundle)
                                       └──►  Blob Storage / instructions (Private Endpoint)
                                       └──►  Key Vault (CSI Secrets Store)

CI/CD: GitHub Actions → OIDC federation → ACR push → kubectl apply -k
Observability: Log Analytics + Container Insights + AFD/APIM diagnostics
Identity: FusionAuth (OIDC IdP) — either self-hosted in AKS or external
```

Roles played by each layer:

| Layer | Role | Alternative on free tier ([1.5](#15-deploying-on-an-azure-freetrial-subscription)) |
|---|---|---|
| Front Door + WAF | Public entry, DDoS/WAF, TLS termination, global anycast | *Skip* — expose ingress-nginx directly |
| API Management | JWT enforcement, rate-limit, versioning, Front-Door-only ingress | *Skip* — validate JWT in the backend |
| AKS | Container platform, autoscale, network policy | Container Apps or single-node AKS `B2s` |
| Azure SQL | Relational store, PITR, TDE, private endpoint | SQL `Basic` (5 DTU, ~$5/mo) |
| Storage (Blob) | Instruction PDFs, static content | Same, LRS instead of ZRS |
| Key Vault | Secrets, keys, cert store, HSM-backed | Same (Standard) |
| Log Analytics | Central logs + metrics | Same, cap ingestion at 500 MB/day |
| ACR | Container image registry | `Basic` SKU (no private endpoint) |
| FusionAuth | OIDC identity provider | Same |

Total resources at full prod scale: **~50** across networking, identity, data, compute, gateway, monitoring.

---

## 1 — Pre-flight

> **Purpose.** Verify you have every tool, quota, permission, and credit-limit signal you need *before* touching a `Create` operation. A failed deploy halfway through is far more expensive (in time and money) than 15 minutes of checks.

### 1.1 Tools on your workstation

**What & why.** These are the exact CLIs used later. The `az` CLI drives Azure Resource Manager, `bicep` compiles ARM templates, `kubectl`/`helm` drive Kubernetes, `sqlcmd` seeds the database, and `gh` (optional) watches CI runs. Missing any one of them will break its step.

| Tool | Minimum version | Install command (Windows) |
|---|---|---|
| PowerShell | 7.4 | `winget install -e --id Microsoft.PowerShell` |
| Azure CLI | 2.61 | `winget install -e --id Microsoft.AzureCLI` |
| Bicep | 0.28 | `az bicep upgrade` |
| kubectl | 1.29 | `winget install -e --id Kubernetes.kubectl` |
| Helm | 3.14 | `winget install -e --id Helm.Helm` |
| Git | 2.44 | `winget install -e --id Git.Git` |
| sqlcmd (go-sqlcmd) | 1.6 | `winget install -e --id Microsoft.Sqlcmd` |
| Docker Desktop | 25+ | `winget install -e --id Docker.DockerDesktop` |
| GitHub CLI (optional) | 2.50 | `winget install -e --id GitHub.cli` |

```powershell
# Azure CLI extensions used by this runbook
az extension add --name front-door --upgrade
az extension add --name application-insights --upgrade
az bicep upgrade
```

**Sanity check** (all should print a version, none should error):

```powershell
pwsh --version; az version --output table; bicep --version; kubectl version --client=true; helm version --short; sqlcmd --version; git --version
```

### 1.2 Azure prerequisites

**What & why.** You need enough **role permissions** to *create* role assignments (the deploy hands the app its own identities), a **DNS zone** you control (for the public hostname + TLS), and enough **quota** in your target region (a shared subscription with other apps can run out of vCPUs quickly).

- **Subscription** where you have the **Owner** role (needed to create role assignments for the managed identities). On a free account you *are* Owner by default.
- **Entra ID (Azure AD) tenant** with permission to create **App Registrations** and **groups** (for the SQL AAD admin group).
- **Public DNS zone** you control (Azure DNS, Cloudflare, GoDaddy, etc.) for the app hostname.
- Region quota for AKS, SQL, APIM, Front Door (see [1.5](#15-deploying-on-an-azure-freetrial-subscription) for free-account specifics).

Register the resource providers (idempotent — safe to re-run):

```powershell
'Microsoft.ContainerService','Microsoft.OperationalInsights','Microsoft.Cdn',
'Microsoft.ApiManagement','Microsoft.Sql','Microsoft.KeyVault','Microsoft.Storage',
'Microsoft.Network','Microsoft.ContainerRegistry','Microsoft.ManagedIdentity' |
  ForEach-Object { az provider register --namespace $_ }
```

*Why*: Azure disables provider APIs by default in new subscriptions. If a provider isn't registered when Bicep tries to create one of its resources, the deploy fails with a cryptic `NoRegisteredProviderFound` error.

### 1.3 Estimated monthly cost

**What & why.** Public-cloud bills scale with the SKUs you pick, not the code you write. Read the table before you deploy — if the number surprises you, [1.5](#15-deploying-on-an-azure-freetrial-subscription) shows the alternative.

Rough US East 2 list-price estimate for a **small production** workload (no reserved instances):

| Component | Full prod (USD/mo) | Free/learning (USD/mo) |
|---|---|---|
| AKS control plane (Uptime SLA) | ~$74 | ~$0 (Free tier, no SLA) |
| AKS nodes | ~$500 (4 × `D4s_v5`) | ~$30 (1 × `B2s`) |
| APIM StandardV2 | ~$700 | ~$0 (**skip APIM** — see 1.5) |
| Front Door | ~$350 (Premium) | ~$35 (Standard) or $0 (skip) |
| Azure SQL | ~$180 (GP serverless, 2 vCore) | ~$5 (Basic, 5 DTU) |
| Storage | ~$10 (ZRS) | ~$2 (LRS, no PE) |
| ACR | ~$50 (Premium) | ~$5 (Basic) |
| Key Vault | ~$40 (with 4 PEs) | ~$1 (no PE) |
| Log Analytics | ~$100 (5 GB/day) | ~$5 (500 MB/day cap) |
| **Total** | **~$2,000** | **~$80** |

Use the [Azure Pricing Calculator](https://azure.microsoft.com/pricing/calculator/) with your real numbers before signing off.

### 1.4 Decision matrix (write these down before Step 3)

**What & why.** These strings become part of every resource name and every DNS record. Changing them mid-deploy means renaming resources or worse — recreating them. Decide them now.

| Var | Description | Example |
|---|---|---|
| `namePrefix` | 3–10 lower-case chars, becomes part of every resource name | `repts` |
| `env` | Environment tag | `prod` or `dev` |
| `location` | Azure region | `eastus2` |
| `githubOrg` / `githubRepo` | For OIDC federation | `contoso` / `NodeReactRepoWithAzure` |
| `frontendHostname` | Public FQDN for the SPA | `reports.example.com` |
| `apiHostname` | Public FQDN for the API (usually same as SPA) | `reports.example.com` |
| OIDC issuer | FusionAuth tenant URL | `https://auth.reports.example.com` |
| OIDC audience | API audience claim | `reports-api` |
| SPA OIDC client ID | FusionAuth app client id | `reports-web` |

### 1.5 Deploying on an Azure Free/Trial subscription

> **Read this before Step 4.** If you skip it, the first `az deployment sub create` will either fail because free-tier SKUs are unavailable, or succeed and consume most of your $200 credit within days.

#### 1.5.1 What the free account gives you

| Perk | Value | What it means for this app |
|---|---|---|
| **$200 credit** | 30 days, USD or local equivalent | Enough for **learning** the app but **not** enough to run the full architecture for a month |
| **12 months of free services** | Limited SKUs of AKS control-plane, SQL DB (250 GB), Blob (5 GB), App Service F1, etc. | You get **1 free B1s VM/mo**, 750 hours of AKS control plane, etc. — helpful but not enough for a full multi-node prod |
| **Always-free services** | Static Web Apps Free, Container Apps consumption, Functions consumption, Cosmos DB free tier (1000 RU/s, 25 GB), Key Vault (10K ops) | Great for a stripped-down version |
| **Spending limit ON by default** | Services **shut down** when credit runs out | Prevents surprise bills — but also means your app goes offline mid-demo |

#### 1.5.2 What in the default runbook **will NOT** fit inside the free credit

| Resource | List price | Why it's over-budget |
|---|---|---|
| APIM StandardV2 | ~$700/mo | Alone eats ~$23/day → drains credit in 8 days |
| Front Door Premium + WAF | ~$350/mo | Base + WAF fee, ~$12/day |
| AKS with 4 × `D4s_v5` | ~$500/mo | Node vCPU quota is typically 4 on free — you likely can't create it at all |
| SQL GP serverless 2 vCore | ~$180/mo | Auto-pause helps, but the compute floor still ~$6/day awake |
| Log Analytics 5 GB/day | ~$100/mo | Cheap to cap, expensive when uncapped |

#### 1.5.3 The recommended free-account path

**Two options.** Pick one before Step 4.

**Option A — "Learning" (recommended for the free account):** Deploy the full Bicep template to **explore the architecture**, then **delete the resource group at the end of each work session** (`az group delete -g $RG --yes`). You'll pay only for the hours you leave it running (~$3/hour for the full stack ≈ ~$20 for a full workday). At $200 credit that gives you about **60 hours of hands-on time**.

**Option B — "Long-lived free-scale":** Skip the expensive components. This app *works* without APIM and Front Door — you just lose the WAF, JWT-at-the-gateway, and global anycast. You keep AKS (single small node) + SQL Basic + Blob + Key Vault + ACR Basic. Estimated cost ~$80/mo, well inside the credit if you shut it down when idle.

To follow Option B, do the following **before** running Bicep in Step 4:

1. **Cap your quota risk.** Ask Azure Support (portal → *Help + support* → *New support request* → *Quota*) if you're already at zero D-series quota; request 4 vCPUs of `Standard_B2s` in `eastus2`. This is usually approved automatically.

2. **Set a spending guardrail.** Even with the free-tier spending limit on, create a **budget alert** at $50, $100, $150:

   ```powershell
   $sub = az account show --query id -o tsv
   az consumption budget create `
     --amount 50 --time-grain Monthly `
     --category Cost --budget-name "reports-learn-budget" `
     --start-date (Get-Date -Format 'yyyy-MM-01') `
     --end-date   (Get-Date).AddYears(1).ToString('yyyy-MM-01')
   ```

3. **Use `parameters.free.json`.** Copy `parameters.prod.json` → `parameters.free.json` and change:

   ```json
   {
     "namePrefix":       { "value": "repts" },
     "location":         { "value": "eastus2" },
     "env":              { "value": "dev" },
     "sqlAdminLogin":    { "value": "sqladmin" },
     "githubOrg":        { "value": "YOUR_ORG" },
     "githubRepo":       { "value": "NodeReactRepoWithAzure" },
     "frontendHostname": { "value": "reports-free.example.com" },
     "apiHostname":      { "value": "reports-free.example.com" }
   }
   ```

   **Also patch the Bicep modules** to drop expensive components. Concretely (open [infra/bicep/main.bicep](../infra/bicep/main.bicep)):

   ```bicep
   // Comment out both APIM and Front Door for Option B:
   // module apim 'modules/apim.bicep' = { ... }
   // module afd  'modules/frontdoor.bicep' = { ... }

   // In modules/aks.bicep — free tier + 1 small node:
   sku: { name: 'Base', tier: 'Free' }         // was: Standard
   ...
   { name: 'system', count: 1, vmSize: 'Standard_B2s', ... }
   ...
   // remove the second (user) node pool entirely

   // In modules/sql.bicep — Basic SKU:
   sku: { name: 'Basic', tier: 'Basic', capacity: 5 }

   // In modules/acr.bicep — Basic SKU:
   sku: { name: 'Basic' }

   // In modules/storage.bicep — LRS:
   sku: { name: 'Standard_LRS' }

   // In modules/logs.bicep — cap ingestion:
   properties: {
     dailyQuotaGb: 0.5
     sku: { name: 'PerGB2018' }
   }
   ```

   With APIM/Front Door commented out, in **Step 11** ignore the APIM setup, and in **Step 13** expose the ingress-nginx service publicly with a Standard load-balancer instead of an internal one (in `k8s/helm-values/ingress-nginx-values.yaml` change `azure-load-balancer-internal: "true"` → `"false"` and remove the PLS annotations).

4. **Enable JWT validation in the backend** since APIM won't be there to enforce it. The backend already validates JWTs when `DISABLE_AUTH=false` (default in prod overlay).

5. **Schedule auto-shutdown**:

   ```powershell
   # Stop AKS every evening at 8 PM local
   az aks stop -g $RG -n $AKS
   # Then in the morning:
   az aks start -g $RG -n $AKS
   ```

   Or use an Azure Automation runbook triggered on a schedule. AKS **stopped** clusters incur no compute cost, only the (~$0) control-plane fee.

#### 1.5.4 Monitor your spend

Run this daily; if the remaining balance drops faster than expected, **stop the cluster** (see above) or delete the RG.

```powershell
az consumption usage list --top 10 --query "[].{date:usageStart,resource:instanceName,cost:pretaxCost,currency:currency}" -o table
```

The Cost Management + Billing → Cost analysis blade in the portal is the friendlier UI for this.

#### 1.5.5 When you're done for the day

Even Option B has ~$3/day of idle cost. When you finish a session:

```powershell
# Cheapest: stop the cluster only
az aks stop -g $RG -n $AKS

# Cheapest of all: delete the whole RG (7-day KV soft-delete keeps secrets recoverable)
az group delete -g $RG --yes --no-wait
```

Redeploy tomorrow with the same Bicep — it's idempotent.

---

## 2 — Log in and prepare the subscription

> **Purpose.** Set the active Azure identity + subscription that every later `az` command uses, and confirm you can actually create role assignments (i.e. you have `Owner`).
>
> **Why it matters.** Half of the deployment failures on a new subscription come from either the wrong subscription being selected or from the operator only having `Contributor` (which cannot grant the app its own identities).

```powershell
az login --tenant <YOUR_TENANT_ID>
az account set --subscription "<YOUR_SUB_ID>"

# Export IDs used repeatedly below
$env:AZURE_SUBSCRIPTION_ID = az account show --query id       -o tsv
$env:AZURE_TENANT_ID       = az account show --query tenantId -o tsv
Write-Host "SUB=$env:AZURE_SUBSCRIPTION_ID  TENANT=$env:AZURE_TENANT_ID"
```

Verify your role (must contain `Owner`; on a free account you are Owner by default):

```powershell
$me = az ad signed-in-user show --query id -o tsv
az role assignment list --assignee $me --scope "/subscriptions/$env:AZURE_SUBSCRIPTION_ID" `
  --query "[].roleDefinitionName" -o tsv
```

---

## 3 — Edit production parameters

> **Purpose.** Bake your `namePrefix`, hostnames, and GitHub coordinates into a versioned parameters file. Bicep reads this on every deploy; keeping it in Git means the deploy is auditable and reproducible.
>
> **Why in Git.** Nothing here is a secret. Storing it in Git gives you a diff-able history of "when did we point the app at `reports.example.com`?" — invaluable during incidents.

Open [infra/bicep/parameters.prod.json](../infra/bicep/parameters.prod.json) (or `parameters.free.json` per [1.5](#15-deploying-on-an-azure-freetrial-subscription)) and update:

```json
{
  "namePrefix":       { "value": "repts" },
  "location":         { "value": "eastus2" },
  "env":              { "value": "prod" },
  "sqlAdminLogin":    { "value": "sqladmin" },
  "githubOrg":        { "value": "YOUR_GITHUB_ORG" },
  "githubRepo":       { "value": "NodeReactRepoWithAzure" },
  "frontendHostname": { "value": "reports.example.com" },
  "apiHostname":      { "value": "reports.example.com" }
}
```

Commit and push to `main`:

```powershell
git checkout -b prep/prod-parameters
git add infra/bicep/parameters.prod.json
git commit -m "prod: set deployment parameters"
git push -u origin prep/prod-parameters
```

Open a PR, review the diff, merge.

---

## 4 — Deploy Azure infrastructure with Bicep

> **Purpose.** Create every Azure resource the app needs — VNET, Key Vault, SQL, Storage, ACR, AKS, APIM, Front Door, managed identities — in one atomic, version-controlled operation.
>
> **Why Bicep, not the portal.** Bicep is idempotent, review-able, and reproducible. You can rebuild the entire environment from a clean subscription with **one command**. The portal is fine for exploration but does not scale to real environments.

### 4.1 Preview (what-if)

**What & why.** `what-if` shows *exactly* what will change without changing anything. On a first deploy every action should be `Create`; on subsequent deploys you should see mostly `NoChange`. **A `Delete` line on a first-time deploy means something is wrong — stop and investigate.**

```powershell
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$deploymentName = "reports-prod-$stamp"

az deployment sub what-if `
  --location eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters   infra/bicep/parameters.prod.json
```

### 4.2 Apply

**What & why.** This actually creates the resources. Bicep resolves the resource graph, submits it to Azure Resource Manager, and blocks until every resource returns `Succeeded` or `Failed`. If any resource fails, the whole deploy is marked failed but *partial resources remain* — safe to re-run (it will pick up where it left off).

```powershell
az deployment sub create `
  --name       $deploymentName `
  --location   eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters   infra/bicep/parameters.prod.json
```

Expected duration: **15–25 minutes** (APIM StandardV2 dominates; free-account Option B without APIM/AFD is **~5 min**).

### 4.3 What was created (and why each thing is there)

| Resource | Purpose |
|---|---|
| **VNET + subnets** | Private network boundary. Everything talks over private IPs; no service exposes a public IP except Front Door. |
| **Private DNS zones** | `privatelink.*` zones let the app resolve `sql-*.database.windows.net` → private endpoint IP instead of the public one. |
| **Log Analytics + Container Insights** | Single sink for every log, metric, and audit event. Without this, debugging is guesswork. |
| **Key Vault (PE)** | Central secret store. SQL password, TLS certs, connection strings. RBAC + purge protection prevent accidental deletion. |
| **Storage account (PE) + `instructions` container** | Stores instruction PDFs. Private endpoint keeps traffic off the public internet. |
| **Azure SQL + `reportsdb`** | Transactional store. PITR (35d) + LTR give point-in-time recovery; TDE encrypts at rest. |
| **ACR Premium** | Container image registry. Premium adds private endpoint + content trust + geo-replication. |
| **AKS 1.29** | Container orchestrator. Cilium overlay = network policy; workload identity = passwordless AAD access; CSI = KV secrets on-the-fly. |
| **APIM StandardV2 (VNET)** | JWT gateway + rate limit + versioning. Front Door only talks to APIM via Private Link. |
| **Front Door Premium + WAF** | Public entry, DDoS protection, WAF (OWASP CRS 2.1 + Bot Manager 1.0), global anycast, managed TLS. |
| **Backend managed identity** | The pod's Azure identity. Federated to the AKS OIDC issuer so pods can call SQL/Storage/KV *without ever seeing a password*. |
| **GitHub managed identity** | The CI/CD identity. Federated to `repo:<org>/<repo>` so workflows never need a stored client secret. |

---

## 5 — Capture and export deployment outputs

> **Purpose.** Grab the resource names/IDs Bicep produced and persist them to a local JSON file that later steps re-load.
>
> **Why not just re-query.** Some values (like the AFD endpoint hostname) are needed in commands that also require the AFD profile name — chaining these together every time is error-prone. One capture, many uses.

```powershell
$dep = az deployment sub show --name $deploymentName -o json | ConvertFrom-Json
$out = $dep.properties.outputs

$RG                 = $out.resourceGroup.value
$AKS                = $out.aksName.value
$ACR_LOGIN          = $out.acrLoginServer.value                  # e.g. acrreptsprod.azurecr.io
$ACR                = ($ACR_LOGIN -split '\.')[0]                # e.g. acrreptsprod
$APIM               = $out.apimName.value
$KV                 = $out.keyVaultName.value
$BACKEND_UAMI_CID   = $out.backendUamiClientId.value
$GH_UAMI_CID        = $out.githubUamiClientId.value
$AFD_ID             = $out.frontDoorId.value

# Discover things Bicep didn't output but the runbook needs
$SQL_SERVER_NAME    = az sql server list -g $RG --query "[0].name" -o tsv
$SQL_FQDN           = az sql server show -g $RG -n $SQL_SERVER_NAME --query fullyQualifiedDomainName -o tsv
$STORAGE_NAME       = az storage account list -g $RG --query "[0].name" -o tsv
$AFD_PROFILE_NAME   = az afd profile list -g $RG --query "[0].name" -o tsv
$AFD_ENDPOINT_NAME  = az afd endpoint list -g $RG --profile-name $AFD_PROFILE_NAME --query "[0].name" -o tsv
$AFD_HOSTNAME       = az afd endpoint show  -g $RG --profile-name $AFD_PROFILE_NAME --endpoint-name $AFD_ENDPOINT_NAME --query hostName -o tsv

# Persist for later shells
@{
  RG=$RG; AKS=$AKS; ACR=$ACR; ACR_LOGIN=$ACR_LOGIN; APIM=$APIM; KV=$KV
  BACKEND_UAMI_CID=$BACKEND_UAMI_CID; GH_UAMI_CID=$GH_UAMI_CID; AFD_ID=$AFD_ID
  SQL_SERVER_NAME=$SQL_SERVER_NAME; SQL_FQDN=$SQL_FQDN; STORAGE_NAME=$STORAGE_NAME
  AFD_PROFILE_NAME=$AFD_PROFILE_NAME; AFD_ENDPOINT_NAME=$AFD_ENDPOINT_NAME; AFD_HOSTNAME=$AFD_HOSTNAME
  TENANT_ID=$env:AZURE_TENANT_ID; SUB_ID=$env:AZURE_SUBSCRIPTION_ID
  DEPLOYMENT_NAME=$deploymentName
} | ConvertTo-Json | Set-Content .\.prod-context.json
Write-Host "Saved context to .\.prod-context.json"
```

`.prod-context.json` is in `.gitignore`. Re-load it in a fresh shell with:

```powershell
$ctx = Get-Content .\.prod-context.json | ConvertFrom-Json
$ctx.PSObject.Properties | ForEach-Object { Set-Variable -Name $_.Name -Value $_.Value }
```

*(Free-account Option B: skip `$APIM`, `$AFD_ID`, `$AFD_PROFILE_NAME`, `$AFD_ENDPOINT_NAME`, `$AFD_HOSTNAME`.)*

---

## 6 — Seed the database

> **Purpose.** Create the schema (tables, views, indexes) and load enough sample data that the app has something to display.
>
> **Why now.** Bicep provisions the *server* and empty *database*, but not the schema. Schema-in-Bicep is possible but fragile — DDL belongs in versioned SQL scripts.
>
> **Why AAD auth after seeding.** Seeding uses the SQL admin password (fastest for a one-shot bulk load). Runtime uses managed identity (no password on disk, ever). Section 6.3 wires the switch.

### 6.1 Temporary firewall rule for the dev box

**Why.** The Bicep template disables public network access; you can't run `sqlcmd` from your laptop until you either open your IP or use a Bastion host. A short-lived firewall rule is the practical option.

```powershell
$sqlAdmin = 'sqladmin'
$sqlPwd   = az keyvault secret show --vault-name $KV --name sqlAdminPassword --query value -o tsv

$myIp = (Invoke-RestMethod https://api.ipify.org)
az sql server firewall-rule create -g $RG --server $SQL_SERVER_NAME `
  --name devbox --start-ip-address $myIp --end-ip-address $myIp | Out-Null
```

### 6.2 Apply schema and seed data

**Why three files.** `00_create_db.sql` is idempotent DB creation (safe if it exists), `01_create_compensation.sql` is DDL (tables + FK + view), `02_seed_compensation.sql` is DML (rows). Splitting them means you can re-seed data without re-creating tables.

```powershell
sqlcmd -S $SQL_FQDN -d master    -U $sqlAdmin -P $sqlPwd -i database/ddl/00_create_db.sql
sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -i database/ddl/01_create_compensation.sql
sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -i database/dml/02_seed_compensation.sql

sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -Q "SELECT COUNT(*) AS Rows FROM Compensation;" -h -1
# Expected: 10
```

### 6.3 Grant AAD access to the backend managed identity

**Why.** Passwords in ConfigMaps leak. Passwords in Key Vault still need a service principal to fetch them. AAD-only auth using the pod's own workload identity means **there is no password to leak** — the token is minted on demand and lives ~1 hour in memory.

```powershell
$grpId = az ad group list --display-name "SQL AAD Admins" --query "[0].id" -o tsv
if (-not $grpId) {
  $grpId = az ad group create --display-name "SQL AAD Admins" --mail-nickname sqladmins --query id -o tsv
}

$mePrincipal      = az ad signed-in-user show --query id -o tsv
$backendPrincipal = az identity show -g $RG -n "mi-backend-repts-prod" --query principalId -o tsv
az ad group member add --group $grpId --member-id $mePrincipal      2>$null
az ad group member add --group $grpId --member-id $backendPrincipal 2>$null

az sql server ad-admin create -g $RG -s $SQL_SERVER_NAME --display-name "SQL AAD Admins" --object-id $grpId | Out-Null

sqlcmd -S $SQL_FQDN -d reportsdb -G -i database/ddl/03_grant_backend_aad_user.sql
```

### 6.4 Remove the temporary firewall rule

**Why.** Every open IP is an attack surface. Close it immediately when done.

```powershell
az sql server firewall-rule delete -g $RG --server $SQL_SERVER_NAME --name devbox
```

---

## 7 — Upload sample instruction PDFs

> **Purpose.** Populate the `instructions` blob container so the SPA has files to list.
> **Why.** The backend endpoint `/api/instructions` lists blobs in this container; an empty container means an empty page. Seeding also validates the storage private endpoint end-to-end.

```powershell
az storage blob upload-batch `
  --account-name $STORAGE_NAME `
  --destination  instructions `
  --source       ./database/instructions-samples `
  --auth-mode    login `
  --overwrite    true

az storage blob list `
  --account-name $STORAGE_NAME `
  --container-name instructions `
  --auth-mode login `
  --query "[].name" -o tsv
```

The backend also invokes `ensureContainer()` on boot, so this step is only about seeding real content.

---

## 8 — Wire up GitHub Actions (OIDC, secrets, environments)

> **Purpose.** Give GitHub Actions the ability to push images to ACR and roll out to AKS **without any stored secret**.
> **Why OIDC.** GitHub mints a short-lived OIDC token per workflow run, Azure trusts that token because we created a *federated credential* pointing at the exact `repo:org/repo:environment:production` subject. No PAT, no `AZURE_CREDENTIALS` secret to rotate, no leak surface.

### 8.1 GitHub Environment

**Why.** GitHub environments give you approval gates ("only Bob can trigger prod"), branch restrictions ("only from `main`"), and per-env secrets. Skip this and your prod deploy will trigger on any PR merge without a human in the loop.

In **repo → Settings → Environments** create an environment named **`production`** with:

- **Required reviewers**: at least one platform engineer.
- **Deployment branches**: only `main`.
- (Optional) **Wait timer**: 5 min for safety.

### 8.2 Variables (not secrets — they're not sensitive)

**Why variables, not secrets.** None of these are confidential. Storing them as Variables keeps them visible for troubleshooting; storing them as Secrets would hide them from logs unnecessarily.

**Repo → Settings → Secrets and variables → Actions → Variables → New repository variable**:

| Name | Value |
|---|---|
| `AZURE_CLIENT_ID` | `$GH_UAMI_CID` |
| `AZURE_TENANT_ID` | `$env:AZURE_TENANT_ID` |
| `AZURE_SUBSCRIPTION_ID` | `$env:AZURE_SUBSCRIPTION_ID` |
| `AZURE_RG` | `$RG` |
| `ACR_NAME` | `$ACR` |
| `AKS_NAME` | `$AKS` |
| `AKS_NAMESPACE` | `reports` |
| `IMAGE_REPO_BACKEND` | `reports/backend` |
| `IMAGE_REPO_FRONTEND` | `reports/frontend` |
| `VITE_API_BASE_URL` | `https://reports.example.com` |
| `VITE_OIDC_AUTHORITY` | `https://auth.reports.example.com` |
| `VITE_OIDC_CLIENT_ID` | `reports-web` |
| `VITE_OIDC_REDIRECT_URI` | `https://reports.example.com/auth/callback` |
| `VITE_OIDC_POST_LOGOUT_REDIRECT_URI` | `https://reports.example.com/` |

Print them all in one block:

```powershell
Get-Content .\.prod-context.json | ConvertFrom-Json | Format-List
```

### 8.3 No secrets required

The GitHub UAMI already has, via Bicep:

- `AcrPush` on the ACR
- `Azure Kubernetes Service Cluster User Role` on the AKS
- `Contributor` on the RG (for infra workflow)

There are **no PATs, no client secrets, no `AZURE_CREDENTIALS`** to store.

---

## 9 — Bootstrap the AKS cluster

> **Purpose.** Get kubeconfig locally, verify the add-ons Bicep enabled, and install the ingress-nginx controller with a Private Link Service.
> **Why manually and not in Bicep.** Ingress-nginx is a Kubernetes-native workload; Bicep only knows Azure. The controller *creates* an Azure Load Balancer via annotations, but the *manifests* belong to Helm.

### 9.1 Get credentials

**Why `--admin` first.** AKS is configured for Azure RBAC; you need at least one bootstrap where you're guaranteed admin so you can grant yourself the RBAC role. Drop `--admin` for daily work.

```powershell
az aks get-credentials -g $RG -n $AKS --overwrite-existing --admin
kubectl get nodes -o wide
```

### 9.2 Confirm cluster add-ons

**Why.** If CSI Secrets Store or workload-identity webhook pods aren't running, the backend pods will fail to start when Section 10 mounts KV secrets or requests an AAD token. Verify **before** you apply the app.

```powershell
kubectl -n kube-system get pods -l app=secrets-store-csi-driver
kubectl -n kube-system get pods -l app=secrets-store-provider-azure
kubectl -n azure-workload-identity get pods
```

All pods should be `Running`. If any are missing, re-check the AKS module in Bicep.

### 9.3 Install ingress-nginx (internal LB + Private Link Service)

**Why internal LB + PLS.** We do **not** want the ingress reachable from the public internet. Front Door → Private Link → internal LB is the only allowed path in prod. On free-account Option B (no Front Door), flip the annotations to expose the LB publicly.

```powershell
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
  --namespace ingress-nginx --create-namespace `
  -f k8s/helm-values/ingress-nginx-values.yaml

kubectl -n ingress-nginx get svc ingress-nginx-controller -w
```

Once the IP appears (~2 min), `Ctrl+C`.

Verify the Private Link Service was created:

```powershell
$PLS_ID = az network private-link-service list -g $RG --query "[?contains(name,'ingress')].id | [0]" -o tsv
Write-Host "PLS_ID = $PLS_ID"
```

---

## 10 — Render and apply the Kubernetes prod overlay

> **Purpose.** Substitute the real ACR/SQL/KV/OIDC values into the Kustomize overlay templates, then apply the whole thing to the cluster.
> **Why Kustomize + placeholders.** Manifests should be environment-agnostic in Git. A render step fills them per-env at deploy time. Kustomize keeps the base + overlay separation clean without a full templating language like Helm.

### 10.1 Render the overlay

**Why via a script, not by hand.** The overlay has ~12 `PLACEHOLDER_*` tokens across 5 patch files. Doing this by hand every deploy invites typos and leaked values. [scripts/render-prod-overlay.ps1](../scripts/render-prod-overlay.ps1) reads Bicep outputs and does the substitution reproducibly.

```powershell
$SHA = (git rev-parse HEAD)

.\scripts\render-prod-overlay.ps1 `
  -ResourceGroup       $RG `
  -DeploymentName      $DEPLOYMENT_NAME `
  -AcrName             $ACR `
  -SqlServerFqdn       $SQL_FQDN `
  -StorageAccount      $STORAGE_NAME `
  -KeyVaultName        $KV `
  -OidcIssuer          "https://auth.reports.example.com" `
  -OidcAudience        "reports-api" `
  -SpaOrigin           "https://reports.example.com" `
  -FrontendHostname    "reports.example.com" `
  -ImageTag            $SHA `
  -BackendUamiClientId $BACKEND_UAMI_CID `
  -TenantId            $env:AZURE_TENANT_ID
```

Sanity check:

```powershell
Select-String -Path k8s/overlays/prod/**/*.yaml -Pattern 'PLACEHOLDER_' | Measure-Object
# Expected: Count = 0
```

### 10.2 Validate the render

**Why.** `kubectl kustomize` builds the merged manifest locally without touching the cluster — cheap dry-run.

```powershell
kubectl kustomize --load-restrictor=LoadRestrictionsNone k8s/overlays/prod | Out-File $env:TEMP\prod.yaml -Encoding utf8

Select-String -Path $env:TEMP\prod.yaml -Pattern '^kind:' | ForEach-Object { ($_ -split ':')[-1].Trim() } | Group-Object | Format-Table Count,Name -AutoSize
# Expected (17 total):
#   3 NetworkPolicy, 2 Deployment, 2 HorizontalPodAutoscaler, 2 PodDisruptionBudget,
#   2 Service, 2 ServiceAccount, 1 ConfigMap, 1 Ingress, 1 Namespace, 1 SecretProviderClass
```

### 10.3 Commit and push

**Why commit the rendered overlay.** CI/CD needs to apply the *same* manifest you tested. Committing puts it under version control and makes rollbacks trivial (`git revert`).

```powershell
git checkout -b deploy/prod-render-$stamp
git add k8s/overlays/prod
git commit -m "prod: render overlay for deployment $stamp"
git push -u origin deploy/prod-render-$stamp
# Open PR, merge to main
```

### 10.4 First-time apply (bootstrap only)

**Why once, manually.** The very first apply needs to happen *before* CI can run — CI's `kubectl` needs the cluster to already have the `reports` namespace and ServiceAccounts to attach to. After this bootstrap, every subsequent deploy comes from CI.

```powershell
kubectl apply --load-restrictor=LoadRestrictionsNone -k k8s/overlays/prod
kubectl -n reports rollout status deploy/backend  --timeout=5m
kubectl -n reports rollout status deploy/frontend --timeout=5m
kubectl -n reports get pods,svc,ingress
```

Expected: `backend` (3 replicas Ready), `frontend` (2 Ready), an `Ingress` with an internal address.

---

## 11 — Configure API Management

> **Purpose.** Turn empty APIM into an actual gateway: import the OpenAPI spec, add named-values for OIDC config, and apply the JWT-validate + Front-Door-only + CORS policies.
> **Why APIM matters.** It's the *only* place where authentication is centrally enforced. Without APIM, the backend would need its own JWT middleware and every microservice would duplicate that logic.
>
> **Free-account Option B: skip this section.** With no APIM, the backend enforces JWT itself and Front Door talks directly to ingress-nginx (Standard SKU) publicly.

```powershell
$INGRESS_IP = kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}'

.\scripts\configure-apim.ps1 `
  -ResourceGroup     $RG `
  -ApimName          $APIM `
  -OidcIssuer        "https://auth.reports.example.com" `
  -OidcAudience      "reports-api" `
  -SpaOrigin         "https://reports.example.com" `
  -FrontDoorId       $AFD_ID `
  -BackendServiceUrl "http://$INGRESS_IP"
```

**In-VNET smoke test** (from a jumpbox or `kubectl debug`):

```powershell
curl -i "https://$APIM.azure-api.net/api/health"       # 200 OK, no token
curl -i "https://$APIM.azure-api.net/api/compensation" # 401 Unauthorized, no token
```

APIM is unreachable from the public internet — that's the point.

---

## 12 — Approve the Front Door → AKS Private Link Service

> **Purpose.** Wire Front Door to the AKS ingress via Private Link. AKS creates the PLS automatically; you approve the connection AFD has already requested.
> **Why manual approval.** Private Link is designed to be a two-party handshake — one side offers, the other side accepts. This prevents anyone from silently attaching Front Door to your private service.
>
> **Free-account Option B: skip.**

```powershell
.\scripts\approve-frontdoor-pls.ps1 -ResourceGroup $RG
```

Verify:

```powershell
az afd origin list -g $RG --profile-name $AFD_PROFILE_NAME --origin-group-name og-web `
  --query "[].{name:name,privateLinkState:sharedPrivateLinkResource.status}" -o table
```

Every row should say `Approved`. If the AFD web-route was skipped because `aksPlsResourceId` was empty at first deploy, re-run Bicep with the value:

```powershell
az deployment sub create `
  --name       "reports-prod-relink-$(Get-Date -Format 'yyyyMMdd-HHmm')" `
  --location   eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters   infra/bicep/parameters.prod.json `
  --parameters   aksPlsResourceId=$PLS_ID
```

---

## 13 — Custom domain, DNS, and TLS

> **Purpose.** Attach your public hostname (e.g. `reports.example.com`) to Front Door and get an auto-managed TLS certificate.
> **Why not just use the `*.azurefd.net` URL.** SEO, branding, and, more importantly, cookies scoped to your real domain. Also: your users type the branded URL into a bookmark once and forget it.

### 13.1 Add a CNAME at your DNS provider

**Why CNAME, not A.** Front Door endpoints have IPs that change; only the hostname is stable. A CNAME lets Front Door move IPs without you noticing.

```
reports.example.com  CNAME  <AFD_HOSTNAME>  # e.g. web-abc.z01.azurefd.net
```

Get the exact value:

```powershell
Write-Host "CNAME target: $AFD_HOSTNAME"
Resolve-DnsName reports.example.com -Type CNAME
```

### 13.2 Register the custom domain on Front Door

**Why the TXT record.** AFD needs to prove *you* control the domain before it issues a managed cert. The `_dnsauth` TXT record does that; the helper prints the exact value to publish.

```powershell
.\scripts\add-frontdoor-domain.ps1 `
  -ResourceGroup $RG `
  -ProfileName   $AFD_PROFILE_NAME `
  -EndpointName  $AFD_ENDPOINT_NAME `
  -Hostname      "reports.example.com"
```

TLS certs are managed by Front Door (auto-renew, no work needed).

### 13.3 First public browse

Open <https://reports.example.com>. You should see the SPA and be redirected to FusionAuth for sign-in. If TLS says "certificate not yet trusted", wait 5–15 min for AFD to issue the managed cert.

---

## 14 — Configure FusionAuth

> **Purpose.** Turn on the identity provider so the SPA can obtain tokens and APIM (or the backend) can validate them.
> **Why not use Entra ID (Azure AD) as the IdP.** You can — the API contract is the same OIDC. FusionAuth is used here because the fixtures and admin UI are simpler to demo. Swap in Entra by pointing the same `OidcIssuer`/`OidcAudience` variables at your Entra tenant.

### 14.1 If self-hosting inside AKS

```powershell
kubectl create namespace identity
kubectl apply -f k8s/fusionauth/
kubectl -n identity get pods -w
```

Expose it on `auth.reports.example.com` via a second AFD route or a separate ingress. See [docs/07-fusionauth-mailcatcher.md](07-fusionauth-mailcatcher.md).

### 14.2 In the FusionAuth admin UI

Configure:

1. **Tenants** → confirm issuer URL matches `https://auth.reports.example.com`.
2. **Applications** → create/verify `reports-web`:
   - **OAuth type**: PKCE (public client, no secret).
   - **Redirect URLs**: `https://reports.example.com/auth/callback`.
   - **Logout URL**: `https://reports.example.com/`.
   - **Enabled grants**: Authorization Code.
   - **Access Token Signing Key**: RSA.
3. **JWT** → Audience = `reports-api`.
4. **Users** → create at least one test user with the app assigned.

### 14.3 Verify the OIDC discovery endpoint

**Why.** APIM (or the backend) uses this document to fetch signing keys. If issuer strings disagree — even by a trailing slash — every token is rejected.

```powershell
curl "https://auth.reports.example.com/.well-known/openid-configuration" | ConvertFrom-Json | Select-Object issuer,jwks_uri,authorization_endpoint,token_endpoint
```

The `issuer` value must **exactly** match what you passed to `configure-apim.ps1`.

---

## 15 — Trigger CI/CD end-to-end

> **Purpose.** Push a change through the real pipeline to prove that OIDC → ACR → AKS works.
> **Why now.** All future deploys go through CI. If the pipeline is broken you want to know today, not the next time you have a hotfix.

```powershell
"# trigger deploy $(Get-Date -Format o)" | Add-Content backend/README.md
git add backend/README.md
git commit -m "ci: trigger backend deploy"
git push
```

Watch the run:

```powershell
gh run watch --repo <org>/<repo>
```

Each workflow:

1. Logs in via OIDC (no secrets).
2. Builds and pushes to ACR (`reports/backend:$SHA`).
3. `sed`-rewrites the image tag in `k8s/overlays/prod/kustomization.yaml`.
4. `kubectl apply --load-restrictor=LoadRestrictionsNone -k k8s/overlays/prod`.
5. `kubectl rollout status` gates on success.

---

## 16 — Verification checklist

> **Purpose.** Prove the whole path — DNS → AFD → WAF → APIM → ingress → pod → SQL / Blob — is working, with negative tests (e.g. 401 without a token, 403 direct to APIM).
> **Why negative tests matter.** A working happy path doesn't mean auth is enforced. Confirm the *bad* requests are rejected.

Copy-paste the block below into a shell after every deploy:

```powershell
# 1. Public site loads (200)
(Invoke-WebRequest "https://reports.example.com" -MaximumRedirection 0 -SkipHttpErrorCheck).StatusCode
# Expect: 200

# 2. Health via public FQDN
(Invoke-WebRequest "https://reports.example.com/api/health").Content
# Expect: {"status":"ok",...}

# 3. Compensation without a token returns 401 (APIM validate-jwt)
(Invoke-WebRequest "https://reports.example.com/api/compensation" -SkipHttpErrorCheck).StatusCode
# Expect: 401

# 4. Direct APIM hostname from the public internet is blocked (AFD-only)
(Invoke-WebRequest "https://$APIM.azure-api.net/api/health" -SkipHttpErrorCheck).StatusCode
# Expect: 403 (X-Azure-FDID header missing)

# 5. Pods healthy
kubectl -n reports get pods -o wide
# Expect: 3 backend + 2 frontend, all Running, 0 restarts

# 6. HPA active
kubectl -n reports get hpa

# 7. NetworkPolicy in effect
kubectl -n reports get networkpolicy

# 8. SQL online + PITR
az sql db show -g $RG -s $SQL_SERVER_NAME -n reportsdb --query "{state:status,edition:currentServiceObjectiveName}"

# 9. WAF in Prevention mode
az afd security-policy list -g $RG --profile-name $AFD_PROFILE_NAME `
  --query "[].{name:name,mode:properties.parameters.wafPolicy}" -o table

# 10. Diagnostic logs flowing
$law = az monitor log-analytics workspace list -g $RG --query "[0].customerId" -o tsv
az monitor log-analytics query -w $law --analytics-query `
  "AzureDiagnostics | where TimeGenerated > ago(15m) | summarize count() by Category" -o table
# Expect rows for FrontDoorAccessLog, ApiManagementGatewayLogs, kube-apiserver, etc.
```

Manual SPA checks:

- [ ] Sign in redirects to FusionAuth and back.
- [ ] **Compensation Report** renders 10 rows.
- [ ] **Instructions** lists the uploaded PDFs and opens them inline in a new tab.
- [ ] Sign out clears the session and returns to the SPA sign-in view.

---

## 17 — Monitoring, alerting, and dashboards

> **Purpose.** Make sure something (or someone) notices when the app breaks *before* users do.
> **Why layers.** Metrics + logs + alerts serve different purposes: metrics tell you *what* changed, logs tell you *why*, alerts wake you up. Skipping any layer means slow MTTR.

### 17.1 Container Insights

Enabled by Bicep. Open **AKS → Insights** in the portal for pod/CPU/memory heatmaps.

### 17.2 Log Analytics saved searches

**Why saved.** Ad-hoc KQL is fine; a saved search makes the query one click away when the pager fires.

```powershell
$law = az monitor log-analytics workspace list -g $RG --query "[0].id" -o tsv

az monitor log-analytics saved-search create --resource-group $RG `
  --workspace-name (az monitor log-analytics workspace list -g $RG --query "[0].name" -o tsv) `
  --saved-search-id "backend-errors-5m" `
  --category "reports" --display-name "Backend errors (5m)" `
  --saved-query 'ContainerLogV2 | where PodNamespace=="reports" and ContainerName=="backend" | where LogMessage has_any("ERROR","error","stack") | where TimeGenerated > ago(5m) | project TimeGenerated, LogMessage'
```

### 17.3 Recommended alerts

**Why these six.** They catch the most common outage causes: bad deploys (restarts), backend errors (5xx), attacks (WAF spikes), DB pressure (CPU), secret store outage (KV), and storage regressions.

| Alert | Signal | Threshold | Severity |
|---|---|---|---|
| Backend pod restarts | `KubePodInventory` `RestartCount` | > 5 in 15m | Sev 2 |
| APIM 5xx | `ApiManagementGatewayLogs` where `ResponseCode >= 500` | > 1% of requests in 5m | Sev 2 |
| AFD WAF blocks spike | `FrontdoorWebApplicationFirewallLog` | > 100/min | Sev 3 |
| SQL CPU | Azure Monitor metric `cpu_percent` | > 80% for 10m | Sev 3 |
| Key Vault availability | Azure Monitor metric | < 99% over 15m | Sev 1 |
| Storage 5xx | Azure Monitor metric `Transactions` split by response type | > 1% for 5m | Sev 3 |

Example (backend restarts):

```powershell
az monitor scheduled-query create -g $RG `
  --name "backend-pod-restarts" `
  --scopes $law `
  --description "Backend pod restarts > 5 in 15m" `
  --condition "count 'KubePodInventory | where Namespace==\"reports\" and Name startswith \"backend\" | summarize sum(ContainerRestartCount)' > 5" `
  --window 15m --evaluation-frequency 5m `
  --severity 2 `
  --action <ACTION_GROUP_ID>
```

Create an **Action Group** with your on-call email/Teams/PagerDuty webhook first.

### 17.4 Application Insights (optional but recommended)

**Why.** AI gives you a dependency map, request-rate/failure-rate/duration ("RED") metrics, and distributed tracing across the SPA → APIM → backend → SQL chain — free debugging superpowers.

Wire the AI connection string from Key Vault into `APPLICATIONINSIGHTS_CONNECTION_STRING` on the backend deployment.

---

## 18 — Backup and disaster recovery

> **Purpose.** Define how much data you can afford to lose (RPO) and how fast you must recover (RTO) — then prove it works.
> **Why quarterly drills.** Backups you don't restore aren't backups; they're wishful thinking.

| Layer | Mechanism | RPO | RTO |
|---|---|---|---|
| Azure SQL | PITR (35d) + LTR (weekly/monthly/yearly) | 5 min | 1 h |
| Blob Storage | GZRS + soft-delete (14d) + versioning + change feed | 15 min | 1 h |
| Key Vault | Purge protection + soft-delete (90d) | 0 | minutes |
| ACR | Geo-replication (add secondary region) | 5 min | minutes |
| AKS | Stateless — redeploy from CI | N/A | 30 min |
| APIM | Backup/restore to storage account | 24 h | 1 h |

### 18.1 APIM scheduled backup

```powershell
az apim backup -g $RG -n $APIM `
  --backup-name "apim-$(Get-Date -Format yyyyMMdd)" `
  --storage-account-name $STORAGE_NAME `
  --storage-account-container apim-backups
```

Automate via Azure Automation or a GitHub Action `schedule: cron: '0 3 * * 0'`.

### 18.2 DR drill (quarterly)

**Why quarterly.** The recovery procedure will rot if it's not exercised — dependencies change, permissions drift, someone deletes a script.

1. Restore the latest SQL PITR to a new database `reportsdb-dr`.
2. Point a staging APIM at a rehydrated AKS in a paired region.
3. Verify the smoke tests in Section 16 pass end-to-end.

Document the last drill date in `docs/10-operations-runbook.md`.

---

## 19 — Rollback and hotfix procedures

> **Purpose.** Recover fast when a deploy breaks prod.
> **Why practice it.** The first time you run `kubectl rollout undo` shouldn't be at 3 AM during an incident.

### 19.1 Roll back the app

```powershell
kubectl -n reports rollout undo deploy/backend
kubectl -n reports rollout undo deploy/frontend
kubectl -n reports rollout status deploy/backend --timeout=3m

# Or pin to a specific SHA
kubectl -n reports set image deploy/backend backend=$ACR_LOGIN/reports/backend:<good_sha>
```

### 19.2 Roll back infrastructure

```powershell
az deployment sub list --query "[?starts_with(name,'reports-prod-')].{name:name,ts:properties.timestamp,state:properties.provisioningState}" -o table

git checkout <good_commit> -- infra/bicep/parameters.prod.json infra/bicep/main.bicep infra/bicep/modules
az deployment sub what-if --location eastus2 --template-file infra/bicep/main.bicep --parameters infra/bicep/parameters.prod.json
```

Bicep is idempotent — re-applying the older template converges the drift back.

### 19.3 Hotfix branch flow

```
main ──►────►────►────►
        └─ hotfix/xyz ─► PR ─► merge back to main
```

Branch off `main`, cherry-pick or patch, PR into `main` (or protected `release/*` branch). CI/CD deploys automatically once merged; the production environment approval gates the actual apply.

---

## 20 — Break-glass access

> **Purpose.** Get in to fix things when normal auth is broken.
> **Why documented but restricted.** Break-glass is powerful and audited; the goal is to ensure every use is intentional, logged, and followed by rotation.

### 20.1 Cluster admin fallback

```powershell
az aks get-credentials -g $RG -n $AKS --admin --overwrite-existing
```

`--admin` uses a local admin kubeconfig that bypasses AAD. **Rotate immediately after use:**

```powershell
az aks rotate-cluster-certificates -g $RG -n $AKS
```

### 20.2 SQL AAD admin fallback

If AAD is down:

```powershell
az sql server update -g $RG -n $SQL_SERVER_NAME --enable-public-network true
# fetch $sqlPwd from KV, connect with sqlcmd + $sqlAdmin
az sql server update -g $RG -n $SQL_SERVER_NAME --enable-public-network false
```

### 20.3 Front Door bypass

Point DNS temporarily at the APIM public alias (`<apim>.azure-api.net`) to bypass Front Door while investigating WAF issues. Keep the change < 60 min and record in the incident log.

Every break-glass action **must** create an incident record with justification.

---

## 21 — Post-launch hardening

> **Purpose.** Complete the shortcuts made during initial deploy so the environment matches your target security posture.
> **Why not on day 0.** Some hardening (public network off, private endpoints only) makes the *initial* seed impossible. Do it in a scheduled follow-up within a week.

Complete these within **7 days** of go-live:

- [ ] **Disable SQL public network access**
  `az sql server update -g $RG -n $SQL_SERVER_NAME --enable-public-network false`
- [ ] **Rotate the SQL admin password** and store the new one in Key Vault (only used for break-glass).
- [ ] **Set ACR public network access to Disabled** + add a Private Endpoint.
  `az acr update -n $ACR --public-network-enabled false`
- [ ] **Enable Microsoft Defender** for Storage, SQL, Key Vault, Containers, App Service.
- [ ] **Azure Policy**: assign
  - *Kubernetes cluster containers should only use allowed images* (scope to `$ACR_LOGIN`).
  - *Storage accounts should restrict network access*.
  - *Key vaults should have soft delete enabled*.
- [ ] **WAF geo-block** if audience is limited.
- [ ] **APIM subscription keys required = false** for open endpoints, `true` for others.
- [ ] **AKS OS/node image auto-upgrade** to `NodeImage`.
  `az aks update -g $RG -n $AKS --auto-upgrade-channel node-image`
- [ ] **Delete `.prod-context.json`** from local disk once operations tooling has the values.
- [ ] **Rotate GitHub UAMI federated credentials** annually.

---

## 22 — Day-2 operations cadence

> **Purpose.** A schedule so nothing important gets forgotten. Post it in your ops runbook / wiki.

| Frequency | Task | Owner |
|---|---|---|
| Continuous | CI/CD gates on PR merge | Platform |
| Daily | Review Sev 1/2 alerts | On-call |
| Weekly | APIM backup + retention prune | Platform |
| Weekly | Review WAF blocked requests | Security |
| Monthly | Node image upgrade validation | Platform |
| Monthly | Cost report vs budget | FinOps |
| Quarterly | DR drill (Section 18.2) | Platform + App |
| Quarterly | Secret rotation review (KV, SQL admin) | Security |
| Annually | Bicep module upgrade (API versions) | Platform |
| Annually | Penetration test | Security |

---

## 23 — Decommissioning

> **Purpose.** Tear the environment down cleanly when it's no longer needed — and importantly, in a way you can **reverse** for 90 days if you deleted something by accident.
> **Why the two-phase.** Purging Key Vault is irreversible; a 90-day soft-delete window gives you a real chance to un-fat-finger yourself.

**Reversible check** — delete the resource group but keep the KV/Storage recoverable for 90 days:

```powershell
az keyvault update -g $RG -n $KV --enable-purge-protection true
az group delete -g $RG --yes --no-wait
```

**Irreversible** — after the 90-day grace period:

```powershell
az keyvault purge -n $KV
az storage account delete -n $STORAGE_NAME -g <graveyard-rg> --yes
```

Delete the GitHub UAMI federated credentials so old CI can no longer authenticate:

```powershell
az identity federated-credential list -g <old-rg> -n mi-github-repts-prod --query "[].name" -o tsv `
  | ForEach-Object { az identity federated-credential delete -g <old-rg> -n mi-github-repts-prod --federated-credential-name $_ }
```

**Free-account users:** run `az group delete` at the end of every session — it's the cheapest way to preserve credit.

---

## 24 — Troubleshooting appendix

> **Purpose.** Concrete fixes for the failures you're statistically most likely to hit. Not exhaustive — but covers >80% of first-deploy support tickets.

### 24.1 Pods CrashLoopBackOff

```powershell
kubectl -n reports logs deploy/backend --tail=200 --previous
kubectl -n reports describe pod -l app=backend | Select-String -Pattern 'Warning|Error|Reason'
```

| Symptom | Fix |
|---|---|
| `Failed to acquire token from AAD` | Federated credential subject mismatch on the UAMI — check the service account name/namespace. |
| `Cannot open server "sql-…" requested by the login` | Backend UAMI not added to SQL AAD admin group, or `03_grant_backend_aad_user.sql` not run. |
| `Container failed to start: mount csi …` | CSI Secrets Store provider pods not running, or SecretProviderClass references a nonexistent KV secret. |
| `DISABLE_AUTH=true blocked in non-development` | Prod overlay accidentally sets `DISABLE_AUTH` — remove from ConfigMap. |

### 24.2 APIM 401 with a valid token

```powershell
az apim api operation list -g $RG -n $APIM --api-id compensation -o table
az apim api policy show   -g $RG -n $APIM --api-id compensation --format rawxml
```

Confirm the `<openid-config>` URL, `<audience>` and issuer exactly match FusionAuth's discovery document.

### 24.3 Front Door 403 on the public site

```powershell
az afd waf-log list -g $RG --profile-name $AFD_PROFILE_NAME --top 20 -o table
```

If a legitimate request is blocked by CRS 2.1, add an **exclusion** rather than disabling the rule.

### 24.4 Kustomize build errors

- *`security; file '…' is not in or below '…'`* — you forgot `--load-restrictor=LoadRestrictionsNone`.
- *`no matches for kind "Ingress" in version "networking.k8s.io/v1beta1"`* — a patch targets an old API version; update the patch.
- *placeholders still present* — you ran `kubectl apply` before `render-prod-overlay.ps1`.

### 24.5 CI/CD OIDC login fails

```
Error: AADSTS70021: No matching federated identity record found for presented assertion.
```

Fix — the federated credential subject must be exactly `repo:<org>/<repo>:environment:production` or `repo:<org>/<repo>:ref:refs/heads/main`.

```powershell
az identity federated-credential create -g $RG -n mi-github-repts-prod `
  --name gh-prod-env `
  --issuer "https://token.actions.githubusercontent.com" `
  --subject "repo:<org>/<repo>:environment:production" `
  --audiences "api://AzureADTokenExchange"
```

### 24.6 Front Door → APIM: PLS not approved

```powershell
az network private-endpoint-connection list `
  --id (az apim show -g $RG -n $APIM --query id -o tsv) `
  --query "[].{name:name,state:properties.privateLinkServiceConnectionState.status}" -o table
```

Any `Pending` → run `scripts/approve-frontdoor-pls.ps1` again.

### 24.7 Free-account: "SkuNotAvailable" or "QuotaExceeded"

**Symptom.** Bicep deploy fails during AKS/APIM/Front Door creation with `SkuNotAvailable` or `Regional vCPU quota limit reached`.

**Fix.** Your subscription doesn't have the D-series quota (or the region doesn't offer that SKU on trial). Options:

- Switch to Option B in Section 1.5 (`B2s` nodes, Basic SQL).
- Request a quota increase in the portal → *Help + support*.
- Change region — some regions have looser trial quotas than others.

### 24.8 Free-account: spending limit tripped

**Symptom.** All resources suddenly show as `Stopped` or `Suspended`; portal shows a red banner.

**Fix.** Either add a real credit card in *Cost Management → Payment methods* (which converts the subscription to Pay-As-You-Go and lifts the cap), or delete resources and wait for next month's credit. The Free Account spending limit is designed to protect you — don't disable it lightly.

---

## Appendix A — Command index

| Task | Command |
|---|---|
| Deploy infra | `az deployment sub create --template-file infra/bicep/main.bicep --parameters infra/bicep/parameters.prod.json` |
| Render overlay | `scripts/render-prod-overlay.ps1` |
| Configure APIM | `scripts/configure-apim.ps1` |
| Approve PLS | `scripts/approve-frontdoor-pls.ps1` |
| Add custom domain | `scripts/add-frontdoor-domain.ps1` |
| Apply k8s | `kubectl apply --load-restrictor=LoadRestrictionsNone -k k8s/overlays/prod` |
| Rollback app | `kubectl -n reports rollout undo deploy/<name>` |
| Break-glass k8s | `az aks get-credentials -g $RG -n $AKS --admin` |
| Break-glass SQL | `az sql server update --enable-public-network true` |
| Stop AKS (save $$$) | `az aks stop -g $RG -n $AKS` |
| Delete RG (nuclear) | `az group delete -g $RG --yes --no-wait` |

---

## Appendix B — File map

| Path | Purpose |
|---|---|
| [infra/bicep/main.bicep](../infra/bicep/main.bicep) | Subscription-scope deployment |
| [infra/bicep/parameters.prod.json](../infra/bicep/parameters.prod.json) | Prod inputs |
| [k8s/](../k8s/) | Base manifests (12 numbered YAMLs) |
| [k8s/overlays/prod/](../k8s/overlays/prod/) | Prod overlay with 5 patches |
| [scripts/](../scripts/) | 4 helper PowerShell scripts |
| [database/ddl/](../database/ddl/) | Schema + AAD grant DDL |
| [database/dml/02_seed_compensation.sql](../database/dml/02_seed_compensation.sql) | Sample data |
| [.github/workflows/](../.github/workflows/) | 3 pipelines: infra, backend, frontend |
| [docs/10-operations-runbook.md](10-operations-runbook.md) | Day-2 procedures |

---

**End of runbook.** For architecture rationale see [01-architecture.md](01-architecture.md); for local development see [09-local-dev.md](09-local-dev.md).
