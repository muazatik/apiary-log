<#
  One-time, manual: the two Entra ID app registrations the application needs.
    1. `apiary` sign-in app: the SPA signs users in with it and the API validates its tokens
       (single tenant, API scope `access_as_user`, v2 tokens, SPA redirect URIs).
    2. `apiary aws federation`: only exists so the API's managed identity can request a token that
       AWS STS accepts (cross-cloud identity federation, no AWS keys).
  They are created by hand because registering apps through Terraform in CI would need a Microsoft Graph
  permission that only a tenant administrator can consent to (not available on a student tenant).
  Run it in the SAME tenant as your Azure subscription (managed identities can only get tokens for apps there).
  Requires: az login (MFA) as a user allowed to register applications (default for students).
#>
param(
  [string]$WebUrl = ''   # e.g. https://ashy-pond-123.azurestaticapps.net  (can be added later with set-redirect-uri.ps1)
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-Json($obj) { $p = New-TemporaryFile; [IO.File]::WriteAllText($p, ($obj | ConvertTo-Json -Depth 10), $utf8); return $p.FullName }

$tenantId = az account show --query tenantId -o tsv
$redirects = @('http://localhost:5500')
if ($WebUrl) { $redirects += $WebUrl.TrimEnd('/') }

# 1. Sign-in app ---------------------------------------------------------------------------------------
$appId = az ad app create --display-name 'apiary (web + api)' --sign-in-audience AzureADMyOrg `
  --enable-access-token-issuance false --query appId -o tsv
$objectId = az ad app show --id $appId --query id -o tsv
$scopeId = [guid]::NewGuid().ToString()
$patch = @{
  identifierUris = @("api://$appId")
  spa = @{ redirectUris = $redirects }
  api = @{
    requestedAccessTokenVersion = 2
    oauth2PermissionScopes = @(@{
      id = $scopeId; value = 'access_as_user'; type = 'User'; isEnabled = $true
      adminConsentDisplayName = 'Access Apiary Log as the signed-in user'
      adminConsentDescription = 'Allows the app to call the Apiary Log API on behalf of the signed-in user.'
      userConsentDisplayName = 'Access Apiary Log on your behalf'
      userConsentDescription = 'Allows the app to call the Apiary Log API on your behalf.'
    })
  }
}
az rest --method patch --url "https://graph.microsoft.com/v1.0/applications/$objectId" --headers 'Content-Type=application/json' --body "@$(Write-Json $patch)" | Out-Null
az ad sp create --id $appId | Out-Null

# 2. AWS federation app ---------------------------------------------------------------------------------
# Tenant policy only accepts identifier URIs that contain the app ID (or a verified domain).
$fedId = az ad app create --display-name 'apiary aws federation' --sign-in-audience AzureADMyOrg --query appId -o tsv
$fedUri = "api://$fedId"
az ad app update --id $fedId --identifier-uris $fedUri
az ad sp create --id $fedId | Out-Null

Write-Host "`nSet these GitHub repository VARIABLES:"
Write-Host "  ENTRA_CLIENT_ID         = $appId"
Write-Host "  AWS_FEDERATION_AUDIENCE = $fedUri"
Write-Host "(tenant: $tenantId, same as AZURE_TENANT_ID)"
if (-not $WebUrl) { Write-Host "After the first deploy run: ./scripts/set-redirect-uri.ps1 -ClientId $appId -WebUrl <web_url>" }
