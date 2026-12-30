// Deployed by CI. Everything it references is created by bootstrap.bicep.
param location string = resourceGroup().location
param entraClientId string

@description('Public hostname. Its CNAME and asuid TXT records must exist before deployment.')
param hostname string

var name = 'azure-mcp'
var image = 'mcr.microsoft.com/azure-sdk/azure-mcp:4.0.0-beta.14'
var loginEndpoint = az.environment().authentication.loginEndpoint
var mcpUrl = 'https://${hostname}/mcp'

// Claude connectors: https://platform.claude.com/docs/en/api/ip-addresses
var claudeRanges = [
  '160.79.104.0/21'
  '153.61.216.0/21'
]
// Without these validators the certificate cannot renew: https://knowledge.digicert.com/alerts/ip-address-domain-validation
var digicertRanges = [
  '52.78.185.62/32'
  '52.197.215.146/32'
  '216.168.249.9/32'
  '216.168.240.4/32'
  '216.168.247.9/32'
  '202.65.16.4/32'
  '54.185.245.130/32'
  '13.58.90.0/32'
  '52.17.48.104/32'
  '18.193.239.14/32'
  '54.227.165.213/32'
  '54.241.89.140/32'
]

resource environment 'Microsoft.App/managedEnvironments@2024-03-01' existing = {
  name: 'cae-${name}'
}

resource insights 'Microsoft.Insights/components@2020-02-02' existing = {
  name: 'appi-${name}'
}

resource serverIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: 'id-${name}'
}

resource app 'Microsoft.App/containerApps@2025-07-01' = {
  name: name
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${serverIdentity.id}': {} }
  }
  properties: {
    environmentId: environment.id
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 8080
        allowInsecure: false
        ipSecurityRestrictions: [
          for range in concat(claudeRanges, digicertRanges): {
            name: 'allow-${replace(replace(range, '.', '-'), '/', '-')}'
            action: 'Allow'
            ipAddressRange: range
          }
        ]
        // Auto binds the certificate below once it is issued.
        customDomains: [
          { name: hostname, bindingType: 'Auto' }
        ]
      }
    }
    template: {
      containers: [
        {
          name: name
          image: image
          // Never add --dangerously-disable-http-incoming-auth: it would expose the Contributor identity publicly.
          args: [
            '--transport'
            'http'
            '--outgoing-auth-strategy'
            'UseHostingEnvironmentIdentity'
            '--mode'
            'namespace'
          ]
          resources: {
            cpu: json('0.25')
            memory: '0.5Gi'
          }
          env: [
            { name: 'ASPNETCORE_ENVIRONMENT', value: 'Production' }
            { name: 'ASPNETCORE_URLS', value: 'http://+:8080' }
            { name: 'AZURE_TOKEN_CREDENTIALS', value: 'managedidentitycredential' }
            { name: 'AZURE_MCP_INCLUDE_PRODUCTION_CREDENTIALS', value: 'true' }
            { name: 'AZURE_CLIENT_ID', value: serverIdentity.properties.clientId }
            { name: 'AZURE_MCP_COLLECT_TELEMETRY_MICROSOFT', value: 'false' }
            { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', value: insights.properties.ConnectionString }
            { name: 'AzureAd__Instance', value: loginEndpoint }
            { name: 'AzureAd__TenantId', value: tenant().tenantId }
            { name: 'AzureAd__ClientId', value: entraClientId }
            { name: 'McpServer__Resource', value: mcpUrl }
            // The regular v2.0 authority may not support client ID metadata documents.
            { name: 'McpServer__AuthorizationServers__0', value: '${loginEndpoint}${tenant().tenantId}/oauth21/2026-08' }
            // TLS ends at the Container Apps ingress, the only route to this port.
            { name: 'AZURE_MCP_DANGEROUSLY_DISABLE_HTTPS_REDIRECTION', value: 'true' }
            { name: 'AZURE_MCP_DANGEROUSLY_ENABLE_FORWARDED_HEADERS', value: 'true' }
          ]
        }
      ]
      scale: {
        minReplicas: 0
        // One user needs one replica; this also caps the cost.
        maxReplicas: 1
      }
    }
  }
}

resource certificate 'Microsoft.App/managedEnvironments/managedCertificates@2025-07-01' = {
  parent: environment
  name: 'cert-${name}'
  location: location
  properties: {
    subjectName: hostname
    domainControlValidation: 'CNAME'
  }
  // Issuance requires the hostname to be registered on the app first.
  dependsOn: [app]
}

output mcpUrl string = mcpUrl
