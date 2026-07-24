param name string
param location string
param tags object

resource acr 'Microsoft.ContainerRegistry/registries@2023-11-01-preview' = {
  name: name
  location: location
  tags: tags
  sku: { name: 'Premium' }
  properties: {
    adminUserEnabled: false
    publicNetworkAccess: 'Enabled'   // switch to Disabled + PE in prod
    zoneRedundancy: 'Enabled'
    policies: {
      retentionPolicy: { status: 'enabled', days: 30 }
      trustPolicy:     { status: 'disabled', type: 'Notary' }
    }
  }
}

output id          string = acr.id
output name        string = acr.name
output loginServer string = acr.properties.loginServer
