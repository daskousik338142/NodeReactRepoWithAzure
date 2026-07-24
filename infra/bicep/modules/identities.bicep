param location string
param tags object
param backendIdentityName string
param githubIdentityName string
param aksOidcIssuer string
param githubOrg string
param githubRepo string
param keyVaultId string
param storageAccountId string
param sqlServerName string
param sqlDbName string
param acrId string
param aksId string
param resourceGroupId string

// -------- Backend UAMI (workload identity in AKS) --------
resource backendUami 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: backendIdentityName
  location: location
  tags: tags
}

resource backendFic 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: backendUami
  name: 'aks-reports-backend'
  properties: {
    issuer: aksOidcIssuer
    subject: 'system:serviceaccount:reports:backend-sa'
    audiences: [ 'api://AzureADTokenExchange' ]
  }
}

// KV Secrets User on the vault
resource kv 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: last(split(keyVaultId, '/'))
}
resource backendKvRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: kv
  name: guid(kv.id, backendUami.id, 'KvSecretsUser')
  properties: {
    // Key Vault Secrets User
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6')
    principalId: backendUami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// Storage Blob Data Reader
resource sa 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: last(split(storageAccountId, '/'))
}
resource backendBlobRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: sa
  name: guid(sa.id, backendUami.id, 'BlobReader')
  properties: {
    // Storage Blob Data Reader
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '2a2b9908-6ea1-4ae2-8e65-a410df84e7d1')
    principalId: backendUami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// -------- GitHub Actions UAMI --------
resource ghUami 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: githubIdentityName
  location: location
  tags: tags
}

resource ghFicMain 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: ghUami
  name: 'gh-main'
  properties: {
    issuer: 'https://token.actions.githubusercontent.com'
    subject: 'repo:${githubOrg}/${githubRepo}:ref:refs/heads/main'
    audiences: [ 'api://AzureADTokenExchange' ]
  }
}

resource ghFicPr 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: ghUami
  name: 'gh-pr'
  properties: {
    issuer: 'https://token.actions.githubusercontent.com'
    subject: 'repo:${githubOrg}/${githubRepo}:pull_request'
    audiences: [ 'api://AzureADTokenExchange' ]
  }
}

// AcrPush on ACR
resource acr 'Microsoft.ContainerRegistry/registries@2023-11-01-preview' existing = {
  name: last(split(acrId, '/'))
}
resource ghAcrPush 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: acr
  name: guid(acr.id, ghUami.id, 'AcrPush')
  properties: {
    // AcrPush
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '8311e382-0749-4cb8-b61a-304f252e45ec')
    principalId: ghUami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// AKS RBAC Admin + Cluster User on AKS
resource aks 'Microsoft.ContainerService/managedClusters@2024-05-01' existing = {
  name: last(split(aksId, '/'))
}
resource ghAksAdmin 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: aks
  name: guid(aks.id, ghUami.id, 'AksRbacAdmin')
  properties: {
    // Azure Kubernetes Service RBAC Admin
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3498e952-d568-435e-9b2c-8d77e338d7f7')
    principalId: ghUami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}
resource ghAksUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: aks
  name: guid(aks.id, ghUami.id, 'AksClusterUser')
  properties: {
    // Azure Kubernetes Service Cluster User
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4abbcc35-e782-43d8-92c5-2d3f1bd2253f')
    principalId: ghUami.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// NOTE: Grant the backend's SQL AAD user via T-SQL after deployment (see docs/02).
// The SQL server's AAD admin should be a security group; add the backend UAMI to it,
// then run:
//   CREATE USER [<backendIdentityName>] FROM EXTERNAL PROVIDER;
//   ALTER ROLE db_datareader ADD MEMBER [<backendIdentityName>];

output backendClientId  string = backendUami.properties.clientId
output backendPrincipalId string = backendUami.properties.principalId
output githubClientId   string = ghUami.properties.clientId
output githubPrincipalId string = ghUami.properties.principalId
