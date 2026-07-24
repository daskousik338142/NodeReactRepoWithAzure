# 05 — APIM Setup & API Registration

APIM (StandardV2, VNET‑integrated) is provisioned by Bicep. This doc covers importing the API and applying policies.

## 1. Import the OpenAPI spec

```powershell
az apim api import `
  --resource-group rg-<prefix>-dev `
  --service-name apim-<prefix>-dev `
  --api-id reports-api `
  --path api `
  --display-name "Reports API" `
  --specification-format OpenApi `
  --specification-path apim/openapi/reports-api.yaml `
  --subscription-required false
```

`--path api` means the API is reachable at `https://<apim>.azure-api.net/api/...`, matching what the SPA expects.

## 2. Set the backend URL

The backend URL is the **internal** AKS ingress hostname reachable from APIM's VNET subnet:

```powershell
az apim api update `
  --resource-group rg-<prefix>-dev `
  --service-name apim-<prefix>-dev `
  --api-id reports-api `
  --service-url http://backend.reports.svc.cluster.local
```

> When APIM is VNET‑integrated it can resolve `<svc>.<ns>.svc.cluster.local` if you configure a **Private DNS zone** for the cluster's coreDNS zone, OR you can point APIM at the private IP of the ingress LB (recommended, simpler): `http://10.20.0.250` (the fixed IP configured in the ingress values file).

## 3. Apply policies

```powershell
# Global (all APIs)
az apim policy import `
  --resource-group rg-<prefix>-dev --service-name apim-<prefix>-dev `
  --xml-path apim/policies/global-policy.xml

# API-scoped (JWT validate + CORS + rate limit)
az apim api policy import `
  --resource-group rg-<prefix>-dev --service-name apim-<prefix>-dev `
  --api-id reports-api `
  --xml-path apim/policies/reports-api-policy.xml
```

Policies in this repo:

- [apim/policies/global-policy.xml](../apim/policies/global-policy.xml) — inbound correlation id, outbound security headers
- [apim/policies/reports-api-policy.xml](../apim/policies/reports-api-policy.xml) — `validate-jwt` against FusionAuth, `rate-limit-by-key` on `sub`, CORS for the SPA origin

## 4. Products / Subscriptions

For public access from the SPA we set `--subscription-required false`. If you want per‑client throttling later:

```powershell
az apim product create --resource-group rg-<prefix>-dev --service-name apim-<prefix>-dev `
  --product-id reports-web --display-name "Reports Web" `
  --subscription-required true --approval-required false --state published
az apim product api add --resource-group rg-<prefix>-dev --service-name apim-<prefix>-dev `
  --product-id reports-web --api-id reports-api
```

## 5. Custom domain (optional if fronted only by AFD)

If you expose APIM directly at `api.reports.example.com`:

1. Upload wildcard cert to Key Vault (`kv-<prefix>-dev`) as `apim-tls`.
2. Grant APIM's system‑assigned MI `Key Vault Secrets User` (Bicep does this).
3. Configure custom domain:

```powershell
az apim update -g rg-<prefix>-dev -n apim-<prefix>-dev `
  --set hostnameConfigurations='[{"type":"Proxy","hostName":"api.reports.example.com","keyVaultId":"https://kv-<prefix>-dev.vault.azure.net/secrets/apim-tls"}]'
```

## 6. Diagnostics → Log Analytics

Already wired by Bicep (`diagnosticSettings` on the APIM resource) — request logs, exceptions, and gateway metrics flow into `log-<prefix>-dev`.

## 7. Test end‑to‑end

```powershell
# Grab a token from FusionAuth (client credentials flow for smoke test)
$token = (Invoke-RestMethod -Method POST `
  -Uri "https://auth.reports.example.com/oauth2/token" `
  -Body @{ grant_type='client_credentials'; client_id='<id>'; client_secret='<secret>' }).access_token

Invoke-RestMethod -Uri "https://<apim>.azure-api.net/api/compensation" `
  -Headers @{ Authorization = "Bearer $token" }
```
