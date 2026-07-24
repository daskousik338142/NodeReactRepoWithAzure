<#
.SYNOPSIS
  Approves the Private Link Service connection created by Front Door Premium
  against the AKS internal ingress LB.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ResourceGroup,
  [string]$PlsName = 'pls-aks-ingress'
)

$ErrorActionPreference = 'Stop'

Write-Host "==> Listing pending PLS connections on $PlsName..." -ForegroundColor Cyan
$pending = az network private-endpoint-connection list `
  --resource-group $ResourceGroup `
  --name $PlsName `
  --type Microsoft.Network/privateLinkServices `
  --query "[?properties.privateLinkServiceConnectionState.status=='Pending'].{name:name,requester:properties.privateEndpoint.id}" `
  -o json | ConvertFrom-Json

if (-not $pending -or $pending.Count -eq 0) {
  Write-Host "No pending connections. Nothing to do." -ForegroundColor Yellow
  return
}

foreach ($p in $pending) {
  Write-Host "Approving $($p.name)  (requester: $($p.requester))" -ForegroundColor Green
  az network private-endpoint-connection approve `
    --resource-group $ResourceGroup `
    --resource-name $PlsName `
    --type Microsoft.Network/privateLinkServices `
    --name $p.name `
    --description "AFD approved via script" | Out-Null
}

Write-Host "Done." -ForegroundColor Green
