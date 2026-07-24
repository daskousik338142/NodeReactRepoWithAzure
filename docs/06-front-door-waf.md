# 06 — Front Door Premium + WAF

Front Door is the **only** public entry point. It fronts both the SPA (served from AKS) and the API (served from APIM).

## Origins

| Origin group | Origin | Path pattern | Notes |
|---|---|---|---|
| `og-web`  | AKS internal ingress via Private Link Service | `/*`     | Requires Front Door **Premium** for Private Link |
| `og-api`  | APIM (`<apim>.azure-api.net`)                 | `/api/*` | Public FQDN, restricted by APIM inbound IP allow‑list to AFD's IPs |

Bicep creates the Front Door profile, endpoint, both origin groups, and one route per origin group. See [infra/bicep/modules/frontdoor.bicep](../infra/bicep/modules/frontdoor.bicep).

## WAF policy

The Bicep WAF policy attaches:

- **Prevention** mode
- Microsoft_DefaultRuleSet 2.1 (OWASP CRS)
- Microsoft_BotManagerRuleSet 1.0
- Custom rules:
  - Block requests where `Host` != allowed hostnames
  - Rate limit `/api/*` to 600 req/min per client IP
  - GEO allow list (configurable in parameters)

## Approve the Private Link connection

Front Door Premium creates a private endpoint request to the AKS internal LB via a **Private Link Service**. You must approve it once:

```powershell
# Find the pending connection
az network private-endpoint-connection list `
  --resource-group rg-<prefix>-dev `
  --name pls-aks-ingress --type Microsoft.Network/privateLinkServices

# Approve
az network private-endpoint-connection approve `
  --resource-group rg-<prefix>-dev `
  --resource-name pls-aks-ingress --type Microsoft.Network/privateLinkServices `
  --name <connection-name> --description "AFD approved"
```

The Private Link Service is auto‑created by the `service.beta.kubernetes.io/azure-pls-*` annotations on the ingress controller Service (see [k8s/helm-values/ingress-nginx-values.yaml](../k8s/helm-values/ingress-nginx-values.yaml)).

## Custom domain

1. In the AFD endpoint blade → **Domains** → **Add custom domain** → `reports.example.com`.
2. Add the `_dnsauth.reports` TXT record it gives you (see [docs/03](03-networking-dns.md)).
3. Choose **AFD‑managed** cert, then associate the domain with the routes.

## Restrict origins to only accept traffic from AFD

### For APIM origin

Add an inbound policy fragment to APIM (already included):

```xml
<check-header name="X-Azure-FDID" failed-check-httpcode="403" failed-check-error-message="Direct access forbidden" ignore-case="true">
  <value>{{AFD_ID}}</value>
</check-header>
```

Set the `AFD_ID` named value in APIM to your Front Door profile's `frontDoorId` (an output of the Bicep deployment).

### For AKS origin

Private Link ensures traffic only flows from AFD; no additional ACL needed. Optionally, add an `nginx.ingress.kubernetes.io/whitelist-source-range` annotation constrained to AFD's private endpoint IP range.

## Verify

```powershell
# Front Door health probe status
az afd origin-group list --profile-name afd-<prefix>-dev -g rg-<prefix>-dev
az afd endpoint show     --profile-name afd-<prefix>-dev -g rg-<prefix>-dev -n web
```

Browse to `https://reports.example.com` — you should see the React app; `https://reports.example.com/api/health` should hit the backend via APIM.
