# 03 — Networking & DNS

## VNET layout

| Subnet | CIDR | Purpose | Delegation / NSG |
|---|---|---|---|
| `snet-aks`  | 10.20.0.0/22 | AKS node/pod IPs (CNI overlay) | NSG allows egress to AKV/SQL/Blob PE ranges |
| `snet-apim` | 10.20.4.0/27 | APIM StandardV2 subnet | Delegated `Microsoft.Web/serverFarms` (per APIM v2 reqs) |
| `snet-pe`   | 10.20.4.32/27 | Private Endpoints (SQL, Blob, KV) | Default; PE policies disabled |
| `snet-agw`  | 10.20.5.0/27 | Reserved for future App Gateway if needed | — |

Bicep provisions this in [infra/bicep/modules/network.bicep](../infra/bicep/modules/network.bicep).

## Private DNS zones (auto‑created & VNET‑linked)

- `privatelink.database.windows.net`  — Azure SQL
- `privatelink.blob.core.windows.net` — Blob Storage
- `privatelink.vaultcore.azure.net`   — Key Vault

## Public DNS

You own a domain (e.g. `example.com`). Delegate a subdomain to Azure DNS **or** create records at your registrar.

### Required records

| Name | Type | Value | Notes |
|---|---|---|---|
| `reports`     | CNAME | `<afd-endpoint>.z01.azurefd.net` | Public site through Front Door |
| `api.reports` | CNAME | `<apim-name>.azure-api.net`      | Only if you expose APIM directly; otherwise route via Front Door |
| `afdverify.reports` | TXT | (given by Front Door custom‑domain wizard) | Domain validation |
| `_dnsauth.reports`  | TXT | (given by APIM custom‑domain wizard)       | Only if using APIM custom domain |

### Using Azure DNS

```powershell
az network dns zone create -g rg-shared-dns -n example.com

# CNAME to Front Door
az network dns record-set cname set-record `
  -g rg-shared-dns -z example.com --record-set-name reports `
  --cname <afd-endpoint>.z01.azurefd.net

# Verification TXT (value copied from AFD custom-domain blade)
az network dns record-set txt add-record `
  -g rg-shared-dns -z example.com --record-set-name _dnsauth.reports `
  --value "<verification-token>"
```

Update your registrar to point to the four Azure DNS name servers listed on the zone.

## TLS certificates

- **Front Door** — use `AFD‑managed` certs for custom domains (free, auto‑renew).
- **APIM** — upload a wildcard cert (`*.reports.example.com`) to Key Vault; APIM references it via managed identity.
- **Ingress inside AKS** — internal only, uses the private ingress‑nginx TLS cert (self‑signed or from `cert‑manager` + Let's Encrypt DNS‑01 challenge).

## Internal Load Balancer

The Bicep template configures ingress‑nginx (installed in [docs/04](04-aks-setup.md)) as an **internal** Azure Load Balancer using:

```yaml
service.beta.kubernetes.io/azure-load-balancer-internal: "true"
```

This gives ingress a private IP inside `snet-aks`. Front Door and APIM reach it via **Private Link Service** (Front Door Premium) or via VNET peering (APIM v2 subnet in the same VNET).
