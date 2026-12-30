// One-time setup that needs subscription Owner and Entra admin rights. Run by bootstrap.sh, never by CI.
targetScope = 'subscription'

param location string = 'westus2'
param resourceGroupName string = 'rg-azure-mcp-wu2'

@description('Object ID of the only user allowed to sign in.')
param allowedUserObjectId string

@description('OIDC subject of the GitHub environment allowed to deploy.')
param githubSubject string

@description('Public hostname of the MCP server.')
param hostname string

var contributorRoleId = 'b24988ac-6180-42a0-ab88-20f7382dd24c'

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
}

module platform 'platform.bicep' = {
  scope: rg
  params: {
    location: location
    allowedUserObjectId: allowedUserObjectId
    githubSubject: githubSubject
    hostname: hostname
  }
}

resource serverContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(subscription().id, resourceGroupName, 'azure-mcp', contributorRoleId)
  properties: {
    principalId: platform.outputs.serverPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributorRoleId)
  }
}

output resourceGroupName string = rg.name
output entraClientId string = platform.outputs.entraClientId
output entraServicePrincipalId string = platform.outputs.entraServicePrincipalId
output deployClientId string = platform.outputs.deployClientId
output mcpUrl string = platform.outputs.mcpUrl
output cnameTarget string = platform.outputs.cnameTarget
output domainVerificationId string = platform.outputs.domainVerificationId
