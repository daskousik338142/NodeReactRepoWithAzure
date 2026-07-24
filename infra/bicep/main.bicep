// main.bicep — subscription-scope deployment for the Reports application.
// Creates the resource group and all resources.
targetScope = 'subscription'

@description('3-10 char lower-case prefix used to name resources.')
@minLength(3)
@maxLength(10)
param namePrefix string

@description('Azure region for all resources.')
param location string = 'eastus2'

@description('Environment tag (dev, test, prod).')
@allowed([ 'dev', 'test', 'prod' ])
param env string = 'dev'

@description('SQL admin login (not a secret).')
param sqlAdminLogin string = 'sqladmin'

@description('Key Vault secret name where the generated SQL admin password will be stored.')
param sqlAdminPasswordSecretName string = 'sqlAdminPassword'

@description('GitHub org that owns the repo for federated identity.')
param githubOrg string

@description('GitHub repo name for federated identity.')
param githubRepo string

@description('Public hostname for the SPA (e.g. reports.example.com).')
param frontendHostname string

@description('Public hostname for the API (e.g. reports.example.com/api).')
param apiHostname string

@description('Tags applied to every resource.')
param tags object = {
  application: 'reports'
  environment: env
  owner: 'platform'
}

var rgName    = 'rg-${namePrefix}-${env}'
var suffix    = toLower('${namePrefix}${env}')

resource rg 'Microsoft.Resources/resourceGroups@2023-07-01' = {
  name: rgName
  location: location
  tags: tags
}

module logs 'modules/logs.bicep' = {
  scope: rg
  name: 'logs'
  params: {
    name: 'log-${namePrefix}-${env}'
    location: location
    tags: tags
  }
}

module network 'modules/network.bicep' = {
  scope: rg
  name: 'network'
  params: {
    name: 'vnet-${namePrefix}-${env}'
    location: location
    tags: tags
  }
}

module kv 'modules/keyvault.bicep' = {
  scope: rg
  name: 'kv'
  params: {
    name: 'kv-${namePrefix}-${env}'
    location: location
    tags: tags
    peSubnetId: network.outputs.peSubnetId
    logAnalyticsId: logs.outputs.workspaceId
  }
}

module storage 'modules/storage.bicep' = {
  scope: rg
  name: 'storage'
  params: {
    name: toLower('st${suffix}')
    location: location
    tags: tags
    peSubnetId: network.outputs.peSubnetId
    logAnalyticsId: logs.outputs.workspaceId
  }
}

module sql 'modules/sql.bicep' = {
  scope: rg
  name: 'sql'
  params: {
    serverName: 'sql-${namePrefix}-${env}'
    dbName: 'reportsdb'
    location: location
    tags: tags
    adminLogin: sqlAdminLogin
    keyVaultName: kv.outputs.name
    passwordSecretName: sqlAdminPasswordSecretName
    peSubnetId: network.outputs.peSubnetId
    logAnalyticsId: logs.outputs.workspaceId
  }
}

module acr 'modules/acr.bicep' = {
  scope: rg
  name: 'acr'
  params: {
    name: toLower('acr${suffix}')
    location: location
    tags: tags
  }
}

module aks 'modules/aks.bicep' = {
  scope: rg
  name: 'aks'
  params: {
    name: 'aks-${namePrefix}-${env}'
    location: location
    tags: tags
    subnetId: network.outputs.aksSubnetId
    logAnalyticsId: logs.outputs.workspaceId
    acrId: acr.outputs.id
  }
}

module identities 'modules/identities.bicep' = {
  scope: rg
  name: 'identities'
  params: {
    location: location
    tags: tags
    backendIdentityName: 'mi-backend-${namePrefix}-${env}'
    githubIdentityName: 'mi-gh-${namePrefix}-${env}'
    aksOidcIssuer: aks.outputs.oidcIssuerUrl
    githubOrg: githubOrg
    githubRepo: githubRepo
    keyVaultId: kv.outputs.id
    storageAccountId: storage.outputs.id
    sqlServerName: sql.outputs.serverName
    sqlDbName: sql.outputs.dbName
    acrId: acr.outputs.id
    aksId: aks.outputs.id
    resourceGroupId: rg.id
  }
}

module apim 'modules/apim.bicep' = {
  scope: rg
  name: 'apim'
  params: {
    name: 'apim-${namePrefix}-${env}'
    location: location
    tags: tags
    subnetId: network.outputs.apimSubnetId
    logAnalyticsId: logs.outputs.workspaceId
    publisherEmail: 'ops@example.com'
    publisherName: 'Reports Platform'
  }
}

module afd 'modules/frontdoor.bicep' = {
  scope: rg
  name: 'afd'
  params: {
    name: 'afd-${namePrefix}-${env}'
    tags: tags
    frontendHostname: frontendHostname
    apiHostname: apiHostname
    apimHostName: apim.outputs.gatewayHostName
    // Private Link Service for AKS ingress is created by the ingress-nginx Service annotations.
    // Look up its id after AKS is up and add it as an origin via CLI or a second Bicep run.
    aksPlsResourceId: ''
    logAnalyticsId: logs.outputs.workspaceId
  }
}

output resourceGroup string = rg.name
output aksName       string = aks.outputs.name
output acrLoginServer string = acr.outputs.loginServer
output apimName      string = apim.outputs.name
output frontDoorId   string = afd.outputs.frontDoorId
output keyVaultName  string = kv.outputs.name
output backendUamiClientId string = identities.outputs.backendClientId
output githubUamiClientId  string = identities.outputs.githubClientId
