<#
.SYNOPSIS
  Adds a custom domain to the Front Door endpoint, provisions an AFD-managed cert,
  and attaches it to the routes. Requires the _dnsauth TXT record to be created
  first (see the Portal blade for the exact token to publish).
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ResourceGroup,
  [Parameter(Mandatory)][string]$ProfileName,     # e.g. afd-repts-prod
  [string]$EndpointName = 'web',
  [Parameter(Mandatory)][string]$Hostname         # e.g. reports.example.com
)

$ErrorActionPreference = 'Stop'
$safeName = ($Hostname -replace '\.', '-').ToLower()

Write-Host "==> Creating custom domain $Hostname..." -ForegroundColor Cyan
az afd custom-domain create `
  -g $ResourceGroup --profile-name $ProfileName `
  --custom-domain-name $safeName --host-name $Hostname `
  --minimum-tls-version TLS12 `
  --certificate-type ManagedCertificate | Out-Null

$validation = az afd custom-domain show -g $ResourceGroup --profile-name $ProfileName `
  --custom-domain-name $safeName --query 'validationProperties.validationToken' -o tsv

Write-Host ""
Write-Host "Add this TXT record BEFORE continuing:" -ForegroundColor Yellow
Write-Host "  Name:   _dnsauth.$Hostname"
Write-Host "  Value:  $validation"
Write-Host ""
Read-Host "Press ENTER once the TXT record is live (dig +short TXT _dnsauth.$Hostname)"

# Retry association until the certificate is issued
Write-Host "==> Attaching domain to routes..." -ForegroundColor Cyan
$routes = az afd route list -g $ResourceGroup --profile-name $ProfileName --endpoint-name $EndpointName --query '[].name' -o tsv
foreach ($r in $routes) {
  az afd route update -g $ResourceGroup --profile-name $ProfileName --endpoint-name $EndpointName `
    --route-name $r --custom-domains $safeName | Out-Null
  Write-Host "   attached to route $r"
}

Write-Host "Done. Verify at https://$Hostname" -ForegroundColor Green
