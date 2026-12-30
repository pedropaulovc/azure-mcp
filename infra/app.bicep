// Deployed by CI. Everything it references is created by bootstrap.bicep.
param location string = resourceGroup().location
param entraClientId string

@description('Public hostname. Its CNAME and asuid TXT records must exist before deployment.')
param hostname string

var name = 'azure-mcp'
var image = 'mcr.microsoft.com/azure-sdk/azure-mcp:4.0.0-beta.14'
var loginEndpoint = az.environment().authentication.loginEndpoint
var mcpUrl = 'https://${hostname}/mcp'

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
