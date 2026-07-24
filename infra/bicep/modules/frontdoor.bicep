param name string
param tags object
param frontendHostname string
param apiHostname string
param apimHostName string
param aksPlsResourceId string
param logAnalyticsId string

// WAF policy
resource waf 'Microsoft.Network/FrontDoorWebApplicationFirewallPolicies@2024-02-01' = {
  name: '${name}waf'
  location: 'Global'
  tags: tags
  sku: { name: 'Premium_AzureFrontDoor' }
  properties: {
    policySettings: {
      enabledState: 'Enabled'
      mode: 'Prevention'
      requestBodyCheck: 'Enabled'
    }
    managedRules: {
      managedRuleSets: [
        { ruleSetType: 'Microsoft_DefaultRuleSet',       ruleSetVersion: '2.1', ruleSetAction: 'Block' }
        { ruleSetType: 'Microsoft_BotManagerRuleSet',    ruleSetVersion: '1.0', ruleSetAction: 'Block' }
      ]
    }
    customRules: {
      rules: [
        {
          name: 'RateLimitApi'
          enabledState: 'Enabled'
          priority: 100
          ruleType: 'RateLimitRule'
          rateLimitDurationInMinutes: 1
          rateLimitThreshold: 600
          matchConditions: [
            {
              matchVariable: 'RequestUri'
              operator: 'Contains'
              negateCondition: false
              matchValue: [ '/api/' ]
              transforms: [ 'Lowercase' ]
            }
          ]
          action: 'Block'
        }
      ]
    }
  }
}

// Front Door profile (Premium)
resource profile 'Microsoft.Cdn/profiles@2024-02-01' = {
  name: name
  location: 'Global'
  tags: tags
  sku: { name: 'Premium_AzureFrontDoor' }
  properties: {
    originResponseTimeoutSeconds: 60
  }
}

resource endpoint 'Microsoft.Cdn/profiles/afdEndpoints@2024-02-01' = {
  parent: profile
  name: 'web'
  location: 'Global'
  properties: {
    enabledState: 'Enabled'
  }
}

resource sp 'Microsoft.Cdn/profiles/securityPolicies@2024-02-01' = {
  parent: profile
  name: 'waf'
  properties: {
    parameters: {
      type: 'WebApplicationFirewall'
      wafPolicy: { id: waf.id }
      associations: [
        {
          domains: [ { id: endpoint.id } ]
          patternsToMatch: [ '/*' ]
        }
      ]
    }
  }
}

// -------- Web origin group (AKS ingress via Private Link Service) --------
resource ogWeb 'Microsoft.Cdn/profiles/originGroups@2024-02-01' = {
  parent: profile
  name: 'og-web'
  properties: {
    loadBalancingSettings: {
      sampleSize: 4
      successfulSamplesRequired: 3
      additionalLatencyInMilliseconds: 50
    }
    healthProbeSettings: {
      probePath: '/'
      probeRequestType: 'HEAD'
      probeProtocol: 'Https'
      probeIntervalInSeconds: 60
    }
    sessionAffinityState: 'Disabled'
  }
}

resource ogWebOrigin 'Microsoft.Cdn/profiles/originGroups/origins@2024-02-01' = if (!empty(aksPlsResourceId)) {
  parent: ogWeb
  name: 'aks-ingress'
  properties: {
    hostName: 'aks-ingress.internal'   // arbitrary; overridden by PLS host
    httpPort: 80
    httpsPort: 443
    priority: 1
    weight: 1000
    enabledState: 'Enabled'
    enforceCertificateNameCheck: false
    sharedPrivateLinkResource: {
      privateLink: { id: aksPlsResourceId }
      groupId: ''
      requestMessage: 'AFD to AKS'
      privateLinkLocation: resourceGroup().location
    }
  }
}

// -------- API origin group (APIM public FQDN) --------
resource ogApi 'Microsoft.Cdn/profiles/originGroups@2024-02-01' = {
  parent: profile
  name: 'og-api'
  properties: {
    loadBalancingSettings: {
      sampleSize: 4
      successfulSamplesRequired: 3
      additionalLatencyInMilliseconds: 50
    }
    healthProbeSettings: {
      probePath: '/status-0123456789abcdef'
      probeRequestType: 'HEAD'
      probeProtocol: 'Https'
      probeIntervalInSeconds: 60
    }
  }
}

resource ogApiOrigin 'Microsoft.Cdn/profiles/originGroups/origins@2024-02-01' = {
  parent: ogApi
  name: 'apim'
  properties: {
    hostName: apimHostName
    originHostHeader: apimHostName
    httpPort: 80
    httpsPort: 443
    priority: 1
    weight: 1000
    enabledState: 'Enabled'
    enforceCertificateNameCheck: true
  }
}

// -------- Routes --------
resource routeApi 'Microsoft.Cdn/profiles/afdEndpoints/routes@2024-02-01' = {
  parent: endpoint
  name: 'api-route'
  properties: {
    originGroup: { id: ogApi.id }
    supportedProtocols: [ 'Http', 'Https' ]
    patternsToMatch: [ '/api/*' ]
    forwardingProtocol: 'HttpsOnly'
    httpsRedirect: 'Enabled'
    linkToDefaultDomain: 'Enabled'
    enabledState: 'Enabled'
    cacheConfiguration: null
  }
}

resource routeWeb 'Microsoft.Cdn/profiles/afdEndpoints/routes@2024-02-01' = if (!empty(aksPlsResourceId)) {
  parent: endpoint
  name: 'web-route'
  properties: {
    originGroup: { id: ogWeb.id }
    supportedProtocols: [ 'Http', 'Https' ]
    patternsToMatch: [ '/*' ]
    forwardingProtocol: 'HttpsOnly'
    httpsRedirect: 'Enabled'
    linkToDefaultDomain: 'Enabled'
    enabledState: 'Enabled'
  }
}

resource diag 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  scope: profile
  name: 'to-la'
  properties: {
    workspaceId: logAnalyticsId
    logs: [
      { category: 'FrontDoorAccessLog',              enabled: true }
      { category: 'FrontDoorHealthProbeLog',         enabled: true }
      { category: 'FrontDoorWebApplicationFirewallLog', enabled: true }
    ]
    metrics: [ { category: 'AllMetrics', enabled: true } ]
  }
}

// Custom domains (uncomment & configure after DNS TXT verification, then add to routes)
// resource cdWeb 'Microsoft.Cdn/profiles/customDomains@2024-02-01' = { ... hostName: frontendHostname }
// resource cdApi 'Microsoft.Cdn/profiles/customDomains@2024-02-01' = { ... hostName: apiHostname }

output frontDoorId       string = profile.properties.frontDoorId
output endpointHostName  string = endpoint.properties.hostName
output profileName       string = profile.name
