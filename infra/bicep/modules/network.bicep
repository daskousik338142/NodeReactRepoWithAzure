param name string
param location string
param tags object

var addressPrefix = '10.20.0.0/16'

resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ addressPrefix ] }
    subnets: [
      {
        name: 'snet-aks'
        properties: {
          addressPrefix: '10.20.0.0/22'
          privateLinkServiceNetworkPolicies: 'Disabled'
        }
      }
      {
        name: 'snet-apim'
        properties: {
          addressPrefix: '10.20.4.0/27'
          delegations: [
            {
              name: 'apim-delegation'
              properties: { serviceName: 'Microsoft.Web/serverFarms' }
            }
          ]
        }
      }
      {
        name: 'snet-pe'
        properties: {
          addressPrefix: '10.20.4.32/27'
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
      {
        name: 'snet-agw'
        properties: { addressPrefix: '10.20.5.0/27' }
      }
    ]
  }
}

// Private DNS zones + VNET links
var privateZones = [
  'privatelink.database.windows.net'
  'privatelink.blob.core.windows.net'
  'privatelink.vaultcore.azure.net'
]

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' = [for z in privateZones: {
  name: z
  location: 'global'
  tags: tags
}]

resource link 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (z, i) in privateZones: {
  name: '${zone[i].name}/link-${uniqueString(vnet.id)}'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: vnet.id }
  }
}]

output vnetId       string = vnet.id
output aksSubnetId  string = '${vnet.id}/subnets/snet-aks'
output apimSubnetId string = '${vnet.id}/subnets/snet-apim'
output peSubnetId   string = '${vnet.id}/subnets/snet-pe'
output sqlZoneId    string = zone[0].id
output blobZoneId   string = zone[1].id
output kvZoneId     string = zone[2].id
