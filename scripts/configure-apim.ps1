<#
.SYNOPSIS
  Imports the Reports API into APIM, uploads named-values, and applies policies.

.EXAMPLE
  .\scripts\configure-apim.ps1 `
    -ResourceGroup rg-repts-prod `
    -ApimName      apim-repts-prod `
    -OidcIssuer    https://auth.reports.example.com `
    -OidcAudience  reports-api `
    -SpaOrigin     https://reports.example.com `
    -FrontDoorId   00000000-0000-0000-0000-000000000000 `
    -BackendServiceUrl http://10.20.0.250     # AKS internal LB IP
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ResourceGroup,
  [Parameter(Mandatory)][string]$ApimName,
  [Parameter(Mandatory)][string]$OidcIssuer,
  [Parameter(Mandatory)][string]$OidcAudience,
  [Parameter(Mandatory)][string]$SpaOrigin,
  [Parameter(Mandatory)][string]$FrontDoorId,
  [Parameter(Mandatory)][string]$BackendServiceUrl
)

$ErrorActionPreference = 'Stop'
$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..')

Write-Host "==> Uploading named values..." -ForegroundColor Cyan
$nvs = @{
  FUSIONAUTH_ISSUER   = $OidcIssuer
  FUSIONAUTH_AUDIENCE = $OidcAudience
  FUSIONAUTH_JWKS_URI = "$($OidcIssuer.TrimEnd('/'))/.well-known/jwks.json"
  AFD_ID              = $FrontDoorId
  SPA_ORIGIN          = $SpaOrigin
}
foreach ($k in $nvs.Keys) {
  az apim nv create -g $ResourceGroup --service-name $ApimName --named-value-id $k `
    --display-name $k --value $nvs[$k] --secret false 2>$null | Out-Null
  az apim nv update -g $ResourceGroup --service-name $ApimName --named-value-id $k `
    --value $nvs[$k] | Out-Null
  Write-Host "   set $k"
}

Write-Host "==> Importing OpenAPI spec..." -ForegroundColor Cyan
az apim api import `
  --resource-group $ResourceGroup --service-name $ApimName `
  --api-id reports-api --path api `
  --display-name 'Reports API' `
  --specification-format OpenApi `
  --specification-path (Join-Path $repoRoot 'apim/openapi/reports-api.yaml') `
  --subscription-required false | Out-Null

Write-Host "==> Setting backend URL to $BackendServiceUrl..." -ForegroundColor Cyan
az apim api update `
  -g $ResourceGroup --service-name $ApimName `
  --api-id reports-api --service-url $BackendServiceUrl | Out-Null

Write-Host "==> Applying global policy..." -ForegroundColor Cyan
az apim policy import `
  -g $ResourceGroup --service-name $ApimName `
  --xml-path (Join-Path $repoRoot 'apim/policies/global-policy.xml') | Out-Null

Write-Host "==> Applying API policy..." -ForegroundColor Cyan
az apim api policy import `
  -g $ResourceGroup --service-name $ApimName `
  --api-id reports-api `
  --xml-path (Join-Path $repoRoot 'apim/policies/reports-api-policy.xml') | Out-Null

Write-Host "Done." -ForegroundColor Green
