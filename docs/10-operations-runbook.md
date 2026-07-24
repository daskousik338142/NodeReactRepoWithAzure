# 10 — Operations Runbook

## Common tasks

### Rotate SQL admin password

```powershell
$new = [Convert]::ToBase64String((1..32 | %{ [byte](Get-Random -Max 256) }))
az sql server update -g rg-<prefix>-dev -n sql-<prefix>-dev --admin-password $new
az keyvault secret set --vault-name kv-<prefix>-dev --name sqlAdminPassword --value $new
kubectl -n reports rollout restart deploy/backend
```

### Rotate storage account key (prefer managed identity — no rotation)

Managed identity access means keys are not needed. If you still use a key:

```powershell
az storage account keys renew -g rg-<prefix>-dev -n st<prefix>dev --key key1
$k = az storage account keys list -g rg-<prefix>-dev -n st<prefix>dev --query "[0].value" -o tsv
az keyvault secret set --vault-name kv-<prefix>-dev --name storageAccountKey --value $k
kubectl -n reports rollout restart deploy/backend
```

### Scale backend

```powershell
kubectl -n reports scale deploy/backend --replicas=4
```

Or via HPA (already applied): change CPU target in [k8s/40-hpa.yaml](../k8s/40-hpa.yaml).

### Emergency: block traffic at Front Door

```powershell
az afd route update --profile-name afd-<prefix>-dev -g rg-<prefix>-dev `
  --endpoint-name web --route-name web-route --enabled-state Disabled
```

## Observability

- **Container logs**: `kubectl -n reports logs deploy/backend -f`
- **Log Analytics**: `AzureDiagnostics` for APIM, `ContainerLogV2` for pods, `AzureMetrics` for AFD/WAF
- Sample KQL — top failing endpoints (last 1h):

```kusto
ApiManagementGatewayLogs
| where TimeGenerated > ago(1h) and ResponseCode >= 500
| summarize count() by OperationName, ResponseCode
| order by count_ desc
```

- Sample KQL — WAF blocks:

```kusto
AzureDiagnostics
| where Category == "FrontDoorWebApplicationFirewallLog" and action_s == "Block"
| project TimeGenerated, clientIP_s, requestUri_s, ruleName_s
```

## Backup / DR

- SQL: PITR (7 days) enabled by default; LTR configured in Bicep for weekly backups (12 weeks).
- Blob: soft‑delete 14 days + container versioning enabled.
- Key Vault: soft‑delete 90 days + purge protection.
- ACR: geo‑replication (Premium) — enable in Bicep for prod.

## Incident checklist

1. Check AFD health → `az afd endpoint show`
2. Check APIM health → APIM → Health blade
3. Check AKS pods → `kubectl -n reports get pods`
4. Check WAF blocks (KQL above)
5. Check SQL DTU / vCore usage in Portal
