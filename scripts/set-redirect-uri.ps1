<#
  Manual step after the FIRST deploy: Static Web Apps gets a random host name, so the SPA redirect URI
  of the sign-in app can only be registered once that URL is known (it is printed by the deploy workflow).
  Requires: az login as the app's owner (the user who ran bootstrap-entra.ps1).
#>
param(
  [Parameter(Mandatory)][string]$ClientId,
  [Parameter(Mandatory)][string]$WebUrl
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$objectId = az ad app show --id $ClientId --query id -o tsv
$body = @{ spa = @{ redirectUris = @('http://localhost:5500', $WebUrl.TrimEnd('/')) } } | ConvertTo-Json -Depth 5
$p = New-TemporaryFile
[IO.File]::WriteAllText($p, $body, $utf8)
az rest --method patch --url "https://graph.microsoft.com/v1.0/applications/$objectId" --headers 'Content-Type=application/json' --body "@$($p.FullName)" | Out-Null
Write-Host "Redirect URI $WebUrl registered."
