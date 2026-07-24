# 07 — FusionAuth + MailCatcher

FusionAuth is your OIDC provider; MailCatcher captures outbound email for dev/test.

## Option A — In‑cluster (dev/test)

Manifests are in [k8s/fusionauth/](../k8s/fusionauth/).

```powershell
kubectl create namespace identity
kubectl apply -f k8s/fusionauth/
```

This deploys:

- `fusionauth` (Deployment + Service, `ClusterIP`)
- `fusionauth-db` (Postgres via a `StatefulSet` with a PVC)
- `mailcatcher` (Deployment + Service exposing SMTP:1025 and HTTP:1080)
- Ingress `auth.reports.example.com` (internal LB → Front Door)

FusionAuth is configured (via `FUSIONAUTH_APP_KICKSTART_FILE`) with:

- Tenant: `reports`
- Application: `reports-web` with **Authorization Code + PKCE**
- Redirect URIs: `https://reports.example.com/auth/callback`
- SMTP host: `mailcatcher.identity.svc.cluster.local:1025`

Kickstart file: [k8s/fusionauth/kickstart/kickstart.json](../k8s/fusionauth/kickstart/kickstart.json).

Grab the generated **Client ID** / **Client Secret** from FusionAuth UI, then update:

- Frontend `.env` (`VITE_OIDC_CLIENT_ID`, `VITE_OIDC_AUTHORITY`)
- APIM named values (`FUSIONAUTH_ISSUER`, `FUSIONAUTH_AUDIENCE`)
- Key Vault secrets `fusionauthIssuer`, `fusionauthAudience`

## Option B — External FusionAuth

If you host FusionAuth elsewhere, only update the config values above — no manifests needed.

## OIDC settings used by the SPA

| Setting | Value |
|---|---|
| `authority` | `https://auth.reports.example.com` |
| `client_id` | `reports-web` |
| `redirect_uri` | `https://reports.example.com/auth/callback` |
| `response_type` | `code` |
| `scope` | `openid profile email offline_access` |
| PKCE | required |

## JWT claims verified by the backend/APIM

- `iss` == FusionAuth issuer
- `aud` contains `reports-api`
- `exp` valid
- `sub` present (used for rate‑limit key + audit log)

## MailCatcher UI

Port‑forward for local viewing:

```powershell
kubectl -n identity port-forward svc/mailcatcher 1080:1080
# open http://localhost:1080
```
