# azure-mcp

Runs Microsoft's [Azure MCP Server](https://github.com/microsoft/mcp/tree/main/servers/Azure.Mcp.Server) on Azure Container Apps so you can use it from claude.ai. Unofficial.

- **Sign-in:** Entra ID, limited to the user who ran `bootstrap.sh`.
- **Network:** only Anthropic's connector addresses can connect, plus DigiCert's so the certificate can renew. Other MCP clients are blocked unless you add their addresses to `infra/app.bicep`.
- **Azure access:** a managed identity with Contributor on the subscription.
- **Deployment:** GitHub Actions signs in to Azure through workload identity federation. No secrets are stored in GitHub.
- **Cost:** scales to zero after about 5 idle minutes. Waking takes 20 to 70 seconds, so Claude's first attempt may report that it can't reach the server. Wait a minute and retry, or set `minReplicas: 1` in `infra/app.bicep` to pay about $8 a month instead.

## Setup

You need `az`, `gh` and `jq`, subscription Owner and Entra Global Administrator rights, and a domain whose DNS you can edit. Fork this repo, enable Actions on it, then run in your clone:

```shell
./bootstrap.sh mcp.example.com
```

Create the two DNS records it prints, then deploy:

```shell
gh workflow run deploy.yml
```

On Cloudflare, set the CNAME to **DNS only**. Azure needs to see it to issue and renew the certificate.

In claude.ai, open **Settings > Connectors > Add custom connector**, paste the URL that `bootstrap.sh` printed, and choose **Claude's OAuth client (CIMD)**. Entra's support for this sign-in method is in preview.

> [!WARNING]
> Claude can change or delete anything Contributor can. Keep its approval prompts on. Each tool covers a whole Azure service, so the same tool can both read and delete.

Anyone who can push to `main` can deploy code that runs with the server's identity, so treat write access to the repo as Contributor on the subscription.

## Update

Change the image tag in `infra/app.bicep` and push to `main`. Run `bootstrap.sh` again only if you change the hostname, `bootstrap.bicep` or `platform.bicep`.

## Revoke

Disable the **Azure MCP** enterprise application in Entra to block new sign-ins. To cut Azure access, remove the Contributor role from the `id-azure-mcp` managed identity.
