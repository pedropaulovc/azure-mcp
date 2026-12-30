#!/usr/bin/env bash
# One-time setup: Azure platform, Entra app, claude.ai approval, and GitHub OIDC deployment. Safe to re-run.
# Usage: ./bootstrap.sh <hostname>
set -euo pipefail
cd "$(dirname "$0")"

hostname=${1:?usage: ./bootstrap.sh <hostname>}
graph=https://graph.microsoft.com
claude_url=https://claude.ai/oauth/mcp-oauth-client-metadata
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
user_id=$(az ad signed-in-user show --query id -o tsv)

# Only the main branch may use the environment, and only the environment may sign in to Azure.
gh api --method PUT "repos/$repo/environments/production" --silent --input - \
  <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
branches=$(gh api "repos/$repo/environments/production/deployment-branch-policies" --jq '.branch_policies[].name')
if ! grep -qx main <<<"$branches"; then
  gh api --method POST "repos/$repo/environments/production/deployment-branch-policies" -f name=main --silent
fi

# Newer repositories put immutable IDs in the subject, so ask GitHub for the prefix.
subject="$(gh api "repos/$repo/actions/oidc/customization/sub" --jq .sub_claim_prefix):environment:production"

outputs=$(az deployment sub create --name azure-mcp-bootstrap --location westus2 \
  --template-file infra/bootstrap.bicep \
  --parameters allowedUserObjectId="$user_id" githubSubject="$subject" hostname="$hostname" \
  --query properties.outputs -o json)
output() { jq -r --arg k "$1" '.[$k].value' <<<"$outputs"; }

claude_sp=$(az rest --headers ConsistencyLevel=eventual \
  --url "$graph/beta/servicePrincipals/microsoft.graph.agentIdentity?\$count=true&\$filter=clientIdMetadataDocumentUrl eq '$claude_url'" \
  --query 'value[0].id' -o tsv)
if [[ -z $claude_sp ]]; then
  claude_sp=$(az rest --method post --url "$graph/beta/servicePrincipals/microsoft.graph.agentIdentity" \
    --body "$(jq -n --arg url "$claude_url" --arg sponsor "$graph/v1.0/users/$user_id" \
      '{displayName: "Claude", clientIdMetadataDocumentUrl: $url, "sponsors@odata.bind": [$sponsor]}')" \
    --query id -o tsv)
fi

# Consent for this user only, not the whole tenant.
grant() {
  local resource=$1 scope=$2 existing
  existing=$(az rest --url "$graph/v1.0/oauth2PermissionGrants?\$filter=clientId eq '$claude_sp' and principalId eq '$user_id' and resourceId eq '$resource'" \
    --query 'value[0].id' -o tsv)
  if [[ -n $existing ]]; then
    az rest --method patch --url "$graph/v1.0/oauth2PermissionGrants/$existing" \
      --body "$(jq -n --arg s "$scope" '{scope: $s}')"
    return
  fi
  az rest --method post --url "$graph/v1.0/oauth2PermissionGrants" -o none \
    --body "$(jq -n --arg c "$claude_sp" --arg p "$user_id" --arg r "$resource" --arg s "$scope" \
      '{clientId: $c, consentType: "Principal", principalId: $p, resourceId: $r, scope: $s}')"
}

graph_sp=$(az ad sp show --id 00000003-0000-0000-c000-000000000000 --query id -o tsv)
grant "$(output entraServicePrincipalId)" Mcp.Tools.ReadWrite
grant "$graph_sp" "openid profile offline_access"

set_variable() { gh variable set "$1" --env production --body "$2"; }
set_variable AZURE_TENANT_ID "$(az account show --query tenantId -o tsv)"
set_variable AZURE_SUBSCRIPTION_ID "$(az account show --query id -o tsv)"
set_variable AZURE_CLIENT_ID "$(output deployClientId)"
set_variable AZURE_RESOURCE_GROUP "$(output resourceGroupName)"
set_variable ENTRA_CLIENT_ID "$(output entraClientId)"
set_variable MCP_HOSTNAME "$hostname"

cat <<EOF
Create these DNS records before deploying, without a CDN proxy in front:
  CNAME  $hostname        $(output cnameTarget)
  TXT    asuid.$hostname  $(output domainVerificationId)

Connector URL, once CI has deployed: $(output mcpUrl)
EOF
