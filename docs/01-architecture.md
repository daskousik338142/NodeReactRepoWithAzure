# 01 — Architecture

## High‑level diagram

```mermaid
flowchart LR
  User[Browser User] -->|HTTPS| DNS[(Public DNS<br/>reports.example.com)]
  DNS --> AFD[Azure Front Door + WAF]
  AFD -->|/*| ING[AKS Ingress<br/>Internal Load Balancer]
  AFD -->|/api/*| APIM[Azure API Management]
  APIM -->|VNET link| ING
  ING --> FE[Frontend Pods<br/>React + nginx]
  ING --> BE[Backend Pods<br/>Node.js API]
  BE -->|Private Endpoint| SQL[(Azure SQL DB)]
  BE -->|Private Endpoint| BLOB[(Blob Storage)]
  BE -->|Managed Identity| AKV[(Key Vault)]
  FE -->|OIDC redirect| FA[FusionAuth]
  FA -->|SMTP| MC[MailCatcher]
  subgraph AKS
    ING
    FE
    BE
    FA
    MC
  end
```

## Traffic flow

1. Browser resolves `reports.example.com` → Front Door edge.
2. Front Door (with WAF policy) terminates TLS and forwards:
   - `/api/*` → APIM public endpoint (or private via Private Link Premium).
   - all other paths → AKS Ingress (private) for the React SPA.
3. APIM validates JWT (issued by FusionAuth), applies rate limiting/CORS, and forwards to the backend Service inside AKS over the VNET‑integrated APIM.
4. Backend uses **Managed Identity** to read Key Vault secrets (SQL password, storage keys) via the CSI driver, then queries **Azure SQL** and **Blob Storage** through **Private Endpoints**.
5. FusionAuth issues tokens (Authorization Code + PKCE). MailCatcher receives outbound mail for dev/test.

## Non‑functional requirements addressed

| Concern | Solution |
|---|---|
| Edge security | Azure Front Door Premium + WAF (OWASP + bot rules) |
| API security | APIM `validate-jwt`, rate limit, CORS |
| Secret mgmt | Azure Key Vault + AKS CSI Secret Store driver |
| Data isolation | Private Endpoints for SQL & Storage; AKS in dedicated VNET |
| Identity | FusionAuth OIDC, JWT bearer tokens |
| Observability | Log Analytics workspace + Container Insights + APIM diagnostics |
| CI/CD | GitHub Actions with OIDC federated credential (no PAT) |
| High availability | AKS multi‑zone node pool; Front Door global; SQL zone‑redundant (optional) |

## Component versions (reference)

- Node.js 20 LTS
- React 18 + Vite 5 + TypeScript 5
- AKS Kubernetes 1.29+
- APIM Developer/Standard v2
- Front Door Premium
- Azure SQL — General Purpose serverless
