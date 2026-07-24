<#
.SYNOPSIS
  Renders the k8s prod overlay by replacing PLACEHOLDER_* tokens with real values.

.EXAMPLE
  # After a successful Bicep deploy:
  .\scripts\render-prod-overlay.ps1 `
    -ResourceGroup      rg-repts-prod `
    -DeploymentName     main `
    -AcrName            acrreptsprod `
    -SqlServerFqdn      sql-repts-prod.database.windows.net `
    -StorageAccount     streptsprod `
    -KeyVaultName       kv-repts-prod `
    -OidcIssuer         https://auth.reports.example.com `
    -OidcAudience       reports-api `
    -SpaOrigin          https://reports.example.com `
    -FrontendHostname   reports.example.com `
    -ImageTag           $(git rev-parse HEAD)

  Then: kubectl apply -k k8s/overlays/prod
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ResourceGroup,
  [string]$DeploymentName = 'main',
  [string]$BackendUamiClientId,      # if omitted, read from Bicep outputs
  [string]$TenantId,
  [Parameter(Mandatory)][string]$AcrName,
  [Parameter(Mandatory)][string]$SqlServerFqdn,
  [Parameter(Mandatory)][string]$StorageAccount,
  [Parameter(Mandatory)][string]$KeyVaultName,
  [Parameter(Mandatory)][string]$OidcIssuer,
  [Parameter(Mandatory)][string]$OidcAudience,
  [Parameter(Mandatory)][string]$SpaOrigin,
  [Parameter(Mandatory)][string]$FrontendHostname,
  [Parameter(Mandatory)][string]$ImageTag
)

$ErrorActionPreference = 'Stop'
$overlayDir = Join-Path $PSScriptRoot '..\k8s\overlays\prod'

# Fetch what we don't have from Bicep outputs
if (-not $BackendUamiClientId -or -not $TenantId) {
  Write-Host "Reading Bicep outputs from resource group $ResourceGroup deployment $DeploymentName..." -ForegroundColor Cyan
  $subDep = az deployment sub show --name $DeploymentName --query 'properties.outputs' -o json 2>$null
  if ($LASTEXITCODE -ne 0 -or -not $subDep) {
    throw "Could not read subscription-scope deployment outputs. Pass -BackendUamiClientId and -TenantId manually."
  }
  $outputs = $subDep | ConvertFrom-Json
  if (-not $BackendUamiClientId) { $BackendUamiClientId = $outputs.backendUamiClientId.value }
  if (-not $TenantId)            { $TenantId            = (az account show --query tenantId -o tsv) }
}

$oidcJwks = "$($OidcIssuer.TrimEnd('/'))/.well-known/jwks.json"
$replacements = @{
  'PLACEHOLDER_BACKEND_UAMI_CLIENT_ID' = $BackendUamiClientId
  'PLACEHOLDER_TENANT_ID'              = $TenantId
  'PLACEHOLDER_KEYVAULT_NAME'          = $KeyVaultName
  'PLACEHOLDER_SQL_SERVER_FQDN'        = $SqlServerFqdn
  'PLACEHOLDER_STORAGE_ACCOUNT'        = $StorageAccount
  'PLACEHOLDER_OIDC_ISSUER'            = $OidcIssuer
  'PLACEHOLDER_OIDC_AUDIENCE'          = $OidcAudience
  'PLACEHOLDER_OIDC_JWKS_URI'          = $oidcJwks
  'PLACEHOLDER_SPA_ORIGIN'             = $SpaOrigin
  'PLACEHOLDER_FRONTEND_HOSTNAME'      = $FrontendHostname
  'PLACEHOLDER_ACR'                    = $AcrName
  'PLACEHOLDER_SHA'                    = $ImageTag
}

Get-ChildItem -Path $overlayDir -Recurse -File -Include *.yaml | ForEach-Object {
  $content = Get-Content $_.FullName -Raw
  foreach ($k in $replacements.Keys) {
    $content = $content -replace [regex]::Escape($k), $replacements[$k]
  }
  Set-Content -Path $_.FullName -Value $content -NoNewline
  Write-Host "  patched $($_.Name)" -ForegroundColor DarkGray
}

Write-Host "`nOverlay rendered. Next:" -ForegroundColor Green
Write-Host "  kubectl apply -k k8s/overlays/prod" -ForegroundColor Yellow
