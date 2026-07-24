# 11 — Production Deployment Runbook

> **Scope.** Take the Reports application from an empty Azure subscription to a live, monitored, backed-up, CI/CD-driven production URL. Every command runs from the **repo root** in **PowerShell 7+** on Windows, macOS, or Linux (adjust path separators as needed).
>
> **Audience.** A platform engineer who has never seen this repo before but is comfortable with Azure, Kubernetes, and Git.
>
> **Expected wall-clock time.** ~3 hours the first time, ~30 minutes for subsequent environments once you have a working `parameters.<env>.json`.
>
> The topic docs ([01](01-architecture.md)–[10](10-operations-runbook.md)) are deep reference. This document is *what to run, in what order, and how to know it worked*.

---

## Table of contents

0. [Architecture at a glance](#0--architecture-at-a-glance)
1. [Pre-flight](#1--pre-flight)
2. [Log in and prepare the subscription](#2--log-in-and-prepare-the-subscription)
3. [Edit production parameters](#3--edit-production-parameters)
4. [Deploy Azure infrastructure with Bicep](#4--deploy-azure-infrastructure-with-bicep)
5. [Capture and export deployment outputs](#5--capture-and-export-deployment-outputs)
6. [Seed the database](#6--seed-the-database)
7. [Upload sample instruction PDFs](#7--upload-sample-instruction-pdfs)
8. [Wire up GitHub Actions (OIDC, secrets, environments)](#8--wire-up-github-actions-oidc-secrets-environments)
9. [Bootstrap the AKS cluster](#9--bootstrap-the-aks-cluster)
10. [Render and apply the Kubernetes prod overlay](#10--render-and-apply-the-kubernetes-prod-overlay)
11. [Configure API Management](#11--configure-api-management)
12. [Approve the Front Door → AKS Private Link Service](#12--approve-the-front-door--aks-private-link-service)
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

Total resources: ~50 across networking, identity, data, compute, gateway, monitoring.

---

## 1 — Pre-flight

### 1.1 Tools on your workstation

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

```powershell
# Azure CLI extensions used by this runbook
az extension add --name front-door --upgrade
az extension add --name application-insights --upgrade
az extension add --name storage-preview --upgrade   # optional, for blob-inventory
az bicep upgrade
```

**Sanity check** (all should print a version, none should error):

```powershell
pwsh --version; az version --output table; bicep --version; kubectl version --client=true; helm version --short; sqlcmd --version; git --version
```

### 1.2 Azure prerequisites

- **Subscription** where you have the **Owner** role (needed to create role assignments for the managed identities).
- **Entra ID (Azure AD) tenant** with permission to create **App Registrations** and **groups** (for the SQL AAD admin group).
- Quota for the following in your chosen region:
  - AKS: ≥ 12 vCPU of `Standard_D4s_v5` (2 system + 2 user nodes, room to scale).
  - SQL DB: General Purpose serverless, 2 vCore.
  - APIM: 1 StandardV2 unit (VNET-integrated).
  - Front Door: 1 Premium profile.
- **Public DNS zone** you control (Azure DNS, Cloudflare, GoDaddy, etc.) for the app hostname.

Check quota:

```powershell
az vm list-usage --location eastus2 --query "[?contains(name.value,'standardDSv5')]" -o table
az provider register --namespace Microsoft.ContainerService
az provider register --namespace Microsoft.OperationalInsights
az provider register --namespace Microsoft.Cdn
az provider register --namespace Microsoft.ApiManagement
az provider register --namespace Microsoft.Sql
az provider register --namespace Microsoft.KeyVault
az provider register --namespace Microsoft.Storage
az provider register --namespace Microsoft.Network
az provider register --namespace Microsoft.ContainerRegistry
az provider register --namespace Microsoft.ManagedIdentity
```

### 1.3 Estimated monthly cost

Rough US East 2 list-price estimate for a **small production** workload (no reserved instances):

| Component | Monthly (USD) |
|---|---|
| AKS control plane (Uptime SLA) | ~$74 |
| AKS nodes (4 × `D4s_v5`) | ~$500 |
| APIM StandardV2 | ~$700 |
| Front Door Premium (base + 100 GB) | ~$350 |
| Azure SQL GP serverless, 2 vCore, ~50 GB | ~$180 |
| Storage (LRS, 100 GB + PE) | ~$10 |
| ACR Premium | ~$50 |
| Key Vault + Private Endpoints (x4) | ~$40 |
| Log Analytics (5 GB/day) | ~$100 |
| **Total** | **~$2,000** |

Use the [Azure Pricing Calculator](https://azure.microsoft.com/pricing/calculator/) with your real numbers before signing off.

### 1.4 Decision matrix (write these down before Step 3)

| Var | Description | Example |
|---|---|---|
| `namePrefix` | 3–10 lower-case chars, becomes part of every resource name | `repts` |
| `env` | Environment tag | `prod` |
| `location` | Azure region | `eastus2` |
| `githubOrg` / `githubRepo` | For OIDC federation | `contoso` / `NodeReactRepoWithAzure` |
| `frontendHostname` | Public FQDN for the SPA | `reports.example.com` |
| `apiHostname` | Public FQDN for the API (usually same as SPA) | `reports.example.com` |
| OIDC issuer | FusionAuth tenant URL | `https://auth.reports.example.com` |
| OIDC audience | API audience claim | `reports-api` |
| SPA OIDC client ID | FusionAuth app client id | `reports-web` |

---

## 2 — Log in and prepare the subscription

```powershell
az login --tenant <YOUR_TENANT_ID>
az account set --subscription "<YOUR_SUB_ID>"

# Export IDs used repeatedly below
$env:AZURE_SUBSCRIPTION_ID = az account show --query id       -o tsv
$env:AZURE_TENANT_ID       = az account show --query tenantId -o tsv
Write-Host "SUB=$env:AZURE_SUBSCRIPTION_ID  TENANT=$env:AZURE_TENANT_ID"
```

Verify your role (must be `Owner`):

```powershell
$me = az ad signed-in-user show --query id -o tsv
az role assignment list --assignee $me --scope "/subscriptions/$env:AZURE_SUBSCRIPTION_ID" `
  --query "[].roleDefinitionName" -o tsv
```

---

## 3 — Edit production parameters

Open [infra/bicep/parameters.prod.json](../infra/bicep/parameters.prod.json) and update:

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

### 4.1 Preview (what-if)

```powershell
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$deploymentName = "reports-prod-$stamp"

az deployment sub what-if `
  --location eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters   infra/bicep/parameters.prod.json
```

Review carefully — every `Create` should be intentional. **No `Delete` should appear on a first-time deploy.** If it does, stop and investigate.

### 4.2 Apply

```powershell
az deployment sub create `
  --name       $deploymentName `
  --location   eastus2 `
  --template-file infra/bicep/main.bicep `
  --parameters   infra/bicep/parameters.prod.json
```

Expected duration: **15–25 minutes** (APIM StandardV2 dominates).

### 4.3 What was created

- **Networking** — 1 VNET, subnets for AKS pods+nodes, APIM, private endpoints, ingress internal LB.
- **Private DNS zones** — `privatelink.database.windows.net`, `privatelink.blob.core.windows.net`, `privatelink.vaultcore.azure.net`, `privatelink.azurecr.io`.
- **Log Analytics workspace** with Container Insights enabled.
- **Key Vault** — RBAC, purge protection, private endpoint. SQL admin password auto-generated and stored as secret `sqlAdminPassword`.
- **Storage account** + private endpoint + `instructions` container.
- **Azure SQL** server + `reportsdb` DB, PITR + LTR, TDE, private endpoint. **`publicNetworkAccess` is temporarily enabled** so you can seed it in Step 6 — Step 21 turns it off.
- **ACR Premium** (public today, hardened in Step 21).
- **AKS 1.29** — Cilium overlay, workload identity, CSI Secrets Store, Azure RBAC, private cluster endpoint disabled, autoscaler on.
- **APIM StandardV2** — VNET-integrated (internal), managed cert on `<apim>.azure-api.net`, no APIs yet.
- **Front Door Premium** + **WAF** in **Prevention** mode with **Microsoft_DefaultRuleSet 2.1** + **Microsoft_BotManagerRuleSet 1.0**.
- **Two user-assigned managed identities**:
  - `mi-backend-<prefix>-<env>` — used by backend pods (federated to AKS OIDC issuer).
  - `mi-github-<prefix>-<env>` — used by GitHub Actions (federated to `repo:<org>/<repo>:ref:refs/heads/main` and `:environment:production`).

---

## 5 — Capture and export deployment outputs

Every subsequent step reads these values. **Do not skip.**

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

---

## 6 — Seed the database

### 6.1 Temporary firewall rule for the dev box

```powershell
# Retrieve the SQL admin password from Key Vault
$sqlAdmin = 'sqladmin'
$sqlPwd   = az keyvault secret show --vault-name $KV --name sqlAdminPassword --query value -o tsv

# Whitelist your public IP
$myIp = (Invoke-RestMethod https://api.ipify.org)
az sql server firewall-rule create -g $RG --server $SQL_SERVER_NAME `
  --name devbox --start-ip-address $myIp --end-ip-address $myIp | Out-Null
```

### 6.2 Apply schema and seed data

```powershell
sqlcmd -S $SQL_FQDN -d master    -U $sqlAdmin -P $sqlPwd -i database/ddl/00_create_db.sql
sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -i database/ddl/01_create_compensation.sql
sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -i database/dml/02_seed_compensation.sql

# Spot check
sqlcmd -S $SQL_FQDN -d reportsdb -U $sqlAdmin -P $sqlPwd -Q "SELECT COUNT(*) AS Rows FROM Compensation;" -h -1
# Expected: 10
```

### 6.3 Grant AAD access to the backend managed identity

The app authenticates to SQL with **AAD only** (no passwords). Add the backend UAMI to the SQL AAD admin group, then create a contained-DB user.

```powershell
# 1. Group of SQL AAD admins (once per tenant)
$grpId = az ad group list --display-name "SQL AAD Admins" --query "[0].id" -o tsv
if (-not $grpId) {
  $grpId = az ad group create --display-name "SQL AAD Admins" --mail-nickname sqladmins --query id -o tsv
}

# Add yourself and the backend UAMI as members
$mePrincipal      = az ad signed-in-user show --query id -o tsv
$backendPrincipal = az identity show -g $RG -n "mi-backend-repts-prod" --query principalId -o tsv
az ad group member add --group $grpId --member-id $mePrincipal      2>$null
az ad group member add --group $grpId --member-id $backendPrincipal 2>$null

# 2. Assign the group as SQL server AAD admin (idempotent)
az sql server ad-admin create -g $RG -s $SQL_SERVER_NAME --display-name "SQL AAD Admins" --object-id $grpId | Out-Null

# 3. Create the contained DB user with AAD token
sqlcmd -S $SQL_FQDN -d reportsdb -G -i database/ddl/03_grant_backend_aad_user.sql
```

### 6.4 Remove the temporary firewall rule

```powershell
az sql server firewall-rule delete -g $RG --server $SQL_SERVER_NAME --name devbox
```

---

## 7 — Upload sample instruction PDFs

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

### 8.1 GitHub Environment

In **repo → Settings → Environments** create an environment named **`production`** with:

- **Required reviewers**: at least one platform engineer.
- **Deployment branches**: only `main`.
- (Optional) **Wait timer**: 5 min for safety.

### 8.2 Variables (not secrets — they're not sensitive)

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

**Print them all in one block for copy/paste:**

```powershell
Get-Content .\.prod-context.json | ConvertFrom-Json | Format-List
```

### 8.3 No secrets required

The GitHub UAMI already has:

- `AcrPush` on the ACR
- `Azure Kubernetes Service Cluster User Role` on the AKS
- `Contributor` on the RG (for infra workflow)

…all granted via federated OIDC. There are **no PATs, no client secrets, no `AZURE_CREDENTIALS`** to store.

---

## 9 — Bootstrap the AKS cluster

### 9.1 Get credentials

```powershell
az aks get-credentials -g $RG -n $AKS --overwrite-existing --admin
kubectl get nodes -o wide
```

`--admin` bypasses AAD RBAC for the bootstrap. After the cluster is stable, use `az aks get-credentials -g $RG -n $AKS` (no `--admin`) and grant yourself the `Azure Kubernetes Service RBAC Cluster Admin` role.

### 9.2 Confirm cluster add-ons

```powershell
# CSI Secrets Store (must be enabled by Bicep)
kubectl -n kube-system get pods -l app=secrets-store-csi-driver
kubectl -n kube-system get pods -l app=secrets-store-provider-azure

# Workload identity webhook
kubectl -n azure-workload-identity get pods
```

All pods should be `Running`. If any are missing, re-check the AKS module in Bicep.

### 9.3 Install ingress-nginx (internal LB + Private Link Service)

```powershell
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
  --namespace ingress-nginx --create-namespace `
  -f k8s/helm-values/ingress-nginx-values.yaml

# Wait for EXTERNAL-IP (which will be an internal 10.x address)
kubectl -n ingress-nginx get svc ingress-nginx-controller -w
```

Once the IP appears (~2 min), `Ctrl+C`.

Verify the Private Link Service was created:

```powershell
$PLS_ID = az network private-link-service list -g $RG --query "[?contains(name,'ingress')].id | [0]" -o tsv
Write-Host "PLS_ID = $PLS_ID"
```

Empty string means it isn't there yet — check `k8s/helm-values/ingress-nginx-values.yaml` for the `service.beta.kubernetes.io/azure-pls-*` annotations.

---

## 10 — Render and apply the Kubernetes prod overlay

### 10.1 Render the overlay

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

This rewrites every `PLACEHOLDER_*` token in `k8s/overlays/prod/**`. Sanity check:

```powershell
Select-String -Path k8s/overlays/prod/**/*.yaml -Pattern 'PLACEHOLDER_' | Measure-Object
# Expected: Count = 0
```

### 10.2 Validate the render

```powershell
kubectl kustomize --load-restrictor=LoadRestrictionsNone k8s/overlays/prod | Out-File $env:TEMP\prod.yaml -Encoding utf8

# Structure
Select-String -Path $env:TEMP\prod.yaml -Pattern '^kind:' | ForEach-Object { ($_ -split ':')[-1].Trim() } | Group-Object | Format-Table Count,Name -AutoSize
# Expected (17 total):
#   3 NetworkPolicy, 2 Deployment, 2 HorizontalPodAutoscaler, 2 PodDisruptionBudget,
#   2 Service, 2 ServiceAccount, 1 ConfigMap, 1 Ingress, 1 Namespace, 1 SecretProviderClass
```

### 10.3 Commit and push

```powershell
git checkout -b deploy/prod-render-$stamp
git add k8s/overlays/prod
git commit -m "prod: render overlay for deployment $stamp"
git push -u origin deploy/prod-render-$stamp
# Open PR, merge to main
```

### 10.4 First-time apply (bootstrap only)

CI/CD will re-apply on every push. To prime the cluster now:

```powershell
kubectl apply --load-restrictor=LoadRestrictionsNone -k k8s/overlays/prod
kubectl -n reports rollout status deploy/backend  --timeout=5m
kubectl -n reports rollout status deploy/frontend --timeout=5m
kubectl -n reports get pods,svc,ingress
```

Expected: `backend` (3 replicas Ready), `frontend` (2 Ready), an `Ingress` with an internal address.

---

## 11 — Configure API Management

APIM starts empty. This step imports the OpenAPI spec, uploads named-values, and applies the JWT-validation + Front-Door-ID + CORS policies.

```powershell
$INGRESS_IP = kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
Write-Host "Ingress internal IP = $INGRESS_IP"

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
# From inside the VNET:
curl -i "https://$APIM.azure-api.net/api/health"       # 200 OK, no token
curl -i "https://$APIM.azure-api.net/api/compensation" # 401 Unauthorized, no token
```

You cannot reach APIM directly from the public internet (that's the point).

---

## 12 — Approve the Front Door → AKS Private Link Service

Front Door has an origin group pointing at the Private Link Service. AKS created the PLS; you now approve the pending connection.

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

### 13.1 Add a CNAME at your DNS provider

```
reports.example.com  CNAME  <AFD_HOSTNAME>  # e.g. web-abc.z01.azurefd.net
```

Get the exact value:

```powershell
Write-Host "CNAME target: $AFD_HOSTNAME"
```

Wait until the CNAME resolves:

```powershell
Resolve-DnsName reports.example.com -Type CNAME
```

### 13.2 Register the custom domain on Front Door

The helper script prints the `_dnsauth` TXT record token — you add it, press Enter, and it attaches the domain to the AFD route.

```powershell
.\scripts\add-frontdoor-domain.ps1 `
  -ResourceGroup $RG `
  -ProfileName   $AFD_PROFILE_NAME `
  -EndpointName  $AFD_ENDPOINT_NAME `
  -Hostname      "reports.example.com"
```

TLS certs are **managed by Front Door** (auto-renew, no work needed).

### 13.3 First public browse

Open <https://reports.example.com>. You should see the SPA and be redirected to FusionAuth for sign-in. If TLS says "certificate not yet trusted", wait 5–15 min for AFD to issue the managed cert.

---

## 14 — Configure FusionAuth

### 14.1 If self-hosting inside AKS

```powershell
kubectl create namespace identity
kubectl apply -f k8s/fusionauth/
kubectl -n identity get pods -w
```

Expose it on `auth.reports.example.com` via a second AFD route or a separate ingress. See [docs/07-fusionauth-mailcatcher.md](07-fusionauth-mailcatcher.md).

### 14.2 In the FusionAuth admin UI

1. **Tenants** → confirm the issuer URL matches `https://auth.reports.example.com`.
2. **Applications** → create/verify `reports-web`:
   - **OAuth type**: PKCE (public client, no secret).
   - **Redirect URLs**: `https://reports.example.com/auth/callback`.
   - **Logout URL**: `https://reports.example.com/`.
   - **Enabled grants**: Authorization Code.
   - **Access Token Signing Key**: RSA.
3. **JWT** → Audience = `reports-api`.
4. **Users** → create at least one test user with the app assigned.

### 14.3 Verify the OIDC discovery endpoint

```powershell
curl "https://auth.reports.example.com/.well-known/openid-configuration" | ConvertFrom-Json | Select-Object issuer,jwks_uri,authorization_endpoint,token_endpoint
```

The `issuer` value must **exactly** match the one you passed to `configure-apim.ps1` (trailing slash matters).

---

## 15 — Trigger CI/CD end-to-end

Any push to `main` under `backend/`, `frontend/`, or `infra/` fires the corresponding workflow.

```powershell
# Trivial change to trigger backend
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

Copy-paste the block below into a shell after every deploy. Every command should print the expected output.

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

### 17.1 Container Insights

Enabled by Bicep. Open **AKS → Insights** in the portal for pod/CPU/memory heatmaps.

### 17.2 Log Analytics saved searches

```powershell
$law = az monitor log-analytics workspace list -g $RG --query "[0].id" -o tsv

az monitor log-analytics saved-search create --resource-group $RG `
  --workspace-name (az monitor log-analytics workspace list -g $RG --query "[0].name" -o tsv) `
  --saved-search-id "backend-errors-5m" `
  --category "reports" --display-name "Backend errors (5m)" `
  --saved-query 'ContainerLogV2 | where PodNamespace=="reports" and ContainerName=="backend" | where LogMessage has_any("ERROR","error","stack") | where TimeGenerated > ago(5m) | project TimeGenerated, LogMessage'
```

### 17.3 Recommended alerts

| Alert | Signal | Threshold | Severity |
|---|---|---|---|
| Backend pod restarts | `KubePodInventory` `RestartCount` | > 5 in 15m | Sev 2 |
| APIM 5xx | `ApiManagementGatewayLogs` where `ResponseCode >= 500` | > 1% of requests in 5m | Sev 2 |
| AFD WAF blocks spike | `AzureDiagnostics` `FrontdoorWebApplicationFirewallLog` | > 100/min | Sev 3 |
| SQL DTU/CPU | Azure Monitor metric `cpu_percent` | > 80% for 10m | Sev 3 |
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

Enable AI in the backend by wiring `applicationinsights-connection-string` from Key Vault into `APPLICATIONINSIGHTS_CONNECTION_STRING`. Then dependency map, request rate, and failure rate light up automatically.

---

## 18 — Backup and disaster recovery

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

Automate via a weekly runbook (Azure Automation) or GitHub Action `schedule: cron: '0 3 * * 0'`.

### 18.2 DR drill (quarterly)

1. Restore the latest SQL PITR to a new database `reportsdb-dr`.
2. Point a staging APIM at a rehydrated AKS in a paired region.
3. Verify the smoke tests in Section 16 pass end-to-end.

Document the last drill date in `docs/10-operations-runbook.md`.

---

## 19 — Rollback and hotfix procedures

### 19.1 Roll back the app

```powershell
# By deployment
kubectl -n reports rollout undo deploy/backend
kubectl -n reports rollout undo deploy/frontend
kubectl -n reports rollout status deploy/backend --timeout=3m

# Or pin to a specific SHA
kubectl -n reports set image deploy/backend backend=$ACR_LOGIN/reports/backend:<good_sha>
```

### 19.2 Roll back infrastructure

```powershell
# List recent deployments
az deployment sub list --query "[?starts_with(name,'reports-prod-')].{name:name,ts:properties.timestamp,state:properties.provisioningState}" -o table

# Re-apply the previous known-good parameters/template
git checkout <good_commit> -- infra/bicep/parameters.prod.json infra/bicep/main.bicep infra/bicep/modules
az deployment sub what-if --location eastus2 --template-file infra/bicep/main.bicep --parameters infra/bicep/parameters.prod.json
```

Bicep is idempotent — re-applying the older template converges the drift back.

### 19.3 Hotfix branch flow

```
main ──►────►────►────►
        └─ hotfix/xyz ─► PR ─► merge back to main
```

- Branch off `main`, cherry-pick or patch, PR into `main` (or protected `release/*` branch).
- CI/CD deploys automatically once merged; production environment approval gates.

---

## 20 — Break-glass access

Use only during an incident when normal auth is broken.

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
# then disable again:
az sql server update -g $RG -n $SQL_SERVER_NAME --enable-public-network false
```

### 20.3 Front Door bypass

Point DNS temporarily at the APIM public alias (`<apim>.azure-api.net`) to bypass Front Door while investigating WAF issues. Keep the change < 60 min and record in the incident log.

Every break-glass action **must** create an incident record with justification.

---

## 21 — Post-launch hardening

Complete these within **7 days** of go-live.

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
  `az network front-door waf-policy managed-rules exclusion add …`
- [ ] **APIM subscription keys required = false** for open endpoints, `true` for others.
- [ ] **AKS OS/node image auto-upgrade** to `NodeImage`.
  `az aks update -g $RG -n $AKS --auto-upgrade-channel node-image`
- [ ] **Delete `.prod-context.json`** from local disk once operations tooling has the values.
- [ ] **Rotate GitHub UAMI federated credentials** annually.

---

## 22 — Day-2 operations cadence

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

**Reversible check** — delete the resource group but keep the KV and Storage recoverable for 90 days:

```powershell
# Move Key Vault to a "graveyard" RG so soft-delete keeps secrets
az keyvault update -g $RG -n $KV --enable-purge-protection true

# Then remove the app RG
az group delete -g $RG --yes --no-wait
```

**Irreversible** — after 90-day grace period:

```powershell
az keyvault purge -n $KV
az storage account delete -n $STORAGE_NAME -g <graveyard-rg> --yes
```

Delete the GitHub environment and UAMI federated credentials so old CI can no longer authenticate:

```powershell
az identity federated-credential list -g <old-rg> -n mi-github-repts-prod --query "[].name" -o tsv `
  | ForEach-Object { az identity federated-credential delete -g <old-rg> -n mi-github-repts-prod --federated-credential-name $_ }
```

---

## 24 — Troubleshooting appendix

### 24.1 Pods CrashLoopBackOff

```powershell
kubectl -n reports logs deploy/backend --tail=200 --previous
kubectl -n reports describe pod -l app=backend | Select-String -Pattern 'Warning|Error|Reason'
```

Common causes:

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

Fix — the federated credential subject must be exactly:

```
repo:<org>/<repo>:environment:production
```

or

```
repo:<org>/<repo>:ref:refs/heads/main
```

Recreate:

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
