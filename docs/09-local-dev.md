# 09 — Local Development

## Prerequisites

- Node.js 20 LTS
- Docker Desktop (with Kubernetes optional)
- Azure Data Studio or `sqlcmd`
- Azurite (local Blob emulator) — `npm i -g azurite`
- FusionAuth local (Docker Compose) — optional

## Backend

```powershell
cd backend
Copy-Item .env.example .env
# Edit .env with your SQL + storage + FusionAuth values (or use LocalDb + Azurite)
npm install
npm run dev
```

The API listens on `http://localhost:8080`. Endpoints:

- `GET /api/health`
- `GET /api/compensation` (auth required)
- `GET /api/instructions` (auth required)
- `GET /api/instructions/:name` (auth required, streams PDF)

## Frontend

```powershell
cd frontend
Copy-Item .env.example .env.local
# Set VITE_API_BASE_URL=http://localhost:8080 and VITE_OIDC_* values
npm install
npm run dev
```

Open http://localhost:5173.

## Local FusionAuth + MailCatcher (docker compose)

Create `local/docker-compose.yml` (not committed) or use the k8s manifests via kind/minikube. Minimal compose:

```yaml
services:
  fa-db:
    image: postgres:16
    environment:
      POSTGRES_USER: fusionauth
      POSTGRES_PASSWORD: fusionauth
      POSTGRES_DB: fusionauth
  fusionauth:
    image: fusionauth/fusionauth-app:latest
    depends_on: [fa-db]
    environment:
      DATABASE_URL: jdbc:postgresql://fa-db:5432/fusionauth
      DATABASE_ROOT_USERNAME: fusionauth
      DATABASE_ROOT_PASSWORD: fusionauth
      FUSIONAUTH_APP_MEMORY: 512M
      FUSIONAUTH_APP_KICKSTART_FILE: /usr/local/fusionauth/kickstart/kickstart.json
    ports: ["9011:9011"]
    volumes: ["./kickstart:/usr/local/fusionauth/kickstart"]
  mailcatcher:
    image: schickling/mailcatcher
    ports: ["1025:1025","1080:1080"]
```

## Testing against Azure resources from your dev box

Grant your user `SQL DB Contributor` and `Storage Blob Data Reader` on the dev resources, then use Entra token auth in `.env`:

```
SQL_AUTH=AzureAD
```

Backend uses `@azure/identity`'s `DefaultAzureCredential` when `SQL_AUTH=AzureAD`.
