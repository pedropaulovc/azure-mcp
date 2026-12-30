extension microsoftGraphV1

param location string
param allowedUserObjectId string
param githubSubject string
param hostname string

var name = 'azure-mcp'
var contributorRoleId = 'b24988ac-6180-42a0-ab88-20f7382dd24c'
// The path is required: Entra matches the OAuth `resource` parameter against the app's identifier URI.
var mcpUrl = 'https://${hostname}/mcp'

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${name}'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource insights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-${name}'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logs.id
  }
}

resource environment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: 'cae-${name}'
  location: location
  properties: {
    // Diagnostic settings route the logs, which avoids handing over a workspace key.
    appLogsConfiguration: { destination: 'azure-monitor' }
  }
}

resource environmentLogs 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  name: 'logs'
  scope: environment
  properties: {
    workspaceId: logs.id
    logs: [
      { categoryGroup: 'allLogs', enabled: true }
    ]
  }
}

resource serverIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${name}'
  location: location
}

resource deployIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${name}-deploy'
  location: location

  resource github 'federatedIdentityCredentials' = {
    name: 'github'
    properties: {
      issuer: 'https://token.actions.githubusercontent.com'
      subject: githubSubject
      audiences: ['api://AzureADTokenExchange']
    }
  }
}

resource deployContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, deployIdentity.id, contributorRoleId)
  properties: {
    principalId: deployIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributorRoleId)
  }
}

resource entraApp 'Microsoft.Graph/applications@v1.0' = {
  uniqueName: name
  displayName: 'Azure MCP'
  identifierUris: [mcpUrl]
  api: {
    // Also exempts the app from the tenant policy limiting identifier URIs to verified domains.
    requestedAccessTokenVersion: 2
    oauth2PermissionScopes: [
      {
        id: guid(subscription().id, name, 'Mcp.Tools.ReadWrite')
        value: 'Mcp.Tools.ReadWrite'
        type: 'Admin'
        adminConsentDisplayName: 'Azure MCP Tools ReadWrite'
        adminConsentDescription: 'Call Azure MCP tools'
        isEnabled: true
      }
    ]
  }
}

resource entraServicePrincipal 'Microsoft.Graph/servicePrincipals@v1.0' = {
  appId: entraApp.appId
  // Without this, any tenant user with consent could drive the server's Contributor identity.
  appRoleAssignmentRequired: true
}

resource allowedUser 'Microsoft.Graph/appRoleAssignedTo@v1.0' = {
  appRoleId: '00000000-0000-0000-0000-000000000000'
  principalId: allowedUserObjectId
  resourceId: entraServicePrincipal.id
}

output serverPrincipalId string = serverIdentity.properties.principalId
output deployClientId string = deployIdentity.properties.clientId
output entraClientId string = entraApp.appId
output entraServicePrincipalId string = entraServicePrincipal.id
output mcpUrl string = mcpUrl
output cnameTarget string = '${name}.${environment.properties.defaultDomain}'
output domainVerificationId string = environment.properties.customDomainConfiguration.customDomainVerificationId
