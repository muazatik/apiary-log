<#
  One-time, manual bootstrap for Azure. Everything here exists BEFORE Terraform can run, so it cannot
  be created by Terraform itself (see "Manually created resources" in the README):
    1. Monthly budget + e-mail alerts (created first, before anything that costs money)
    2. Storage account for the Terraform remote state
    3. Entra app registration + federated credentials so GitHub Actions can log in with OIDC (no secret)
    4. Roles for that identity (Contributor, User Access Administrator on the subscription)
  No Microsoft Graph permission is needed: the Azure stack contains no Entra resources.
  Requires: Azure CLI, logged in (az login) as an Owner of the subscription (MFA is mandatory for Azure).
#>
param(
  [Parameter(Mandatory)][string]$SubscriptionId,
  [Parameter(Mandatory)][string]$GithubRepo,   # owner/name
  [Parameter(Mandatory)][string]$AlertEmail,
  [string]$Location = 'westeurope',
  [int]$BudgetUsd = 5
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-Json($obj) { $p = New-TemporaryFile; [IO.File]::WriteAllText($p, ($obj | ConvertTo-Json -Depth 10), $utf8); return $p.FullName }

az account set --subscription $SubscriptionId
$tenantId = az account show --query tenantId -o tsv

# 1. Budget ------------------------------------------------------------------------------------------
$start = (Get-Date -Day 1).ToString('yyyy-MM-01') + 'T00:00:00Z'
$budget = @{ properties = @{
  category = 'Cost'; amount = $BudgetUsd; timeGrain = 'Monthly'
  timePeriod = @{ startDate = $start }
  notifications = @{
    Actual_50  = @{ enabled = $true; operator = 'GreaterThan'; threshold = 50;  thresholdType = 'Actual'; contactEmails = @($AlertEmail) }
    Actual_100 = @{ enabled = $true; operator = 'GreaterThan'; threshold = 100; thresholdType = 'Actual'; contactEmails = @($AlertEmail) }
  } } }
az rest --method put --url "https://management.azure.com/subscriptions/$SubscriptionId/providers/Microsoft.Consumption/budgets/apiary-budget?api-version=2023-05-01" --body "@$(Write-Json $budget)" | Out-Null
Write-Host "Budget of $BudgetUsd USD/month created."

# Resource providers used by the stack
'Microsoft.Storage', 'Microsoft.App', 'Microsoft.DocumentDB', 'Microsoft.KeyVault', 'Microsoft.Web', 'Microsoft.OperationalInsights', 'Microsoft.ManagedIdentity' |
  ForEach-Object { az provider register --namespace $_ --wait | Out-Null }  # unregistered providers fail with a misleading "SubscriptionNotFound"

# 2. Remote state storage ----------------------------------------------------------------------------
$rg = 'rg-apiary-tfstate'
$sa = 'stapiarytf' + (-join ((97..122) + (48..57) | Get-Random -Count 8 | ForEach-Object { [char]$_ }))
az group create --name $rg --location $Location | Out-Null
az storage account create --name $sa --resource-group $rg --location $Location --sku Standard_LRS `
  --allow-blob-public-access false --min-tls-version TLS1_2 | Out-Null
az storage container create --name tfstate --account-name $sa --auth-mode login | Out-Null

# 3. GitHub Actions identity (OIDC federation, no client secret) ---------------------------------------
$appId = az ad app create --display-name 'apiary-github-ci' --query appId -o tsv
az ad sp create --id $appId | Out-Null
# New repos get an immutable-ID subject ("repo:owner@id/name@id:..."); accept both forms.
$prefixes = @("repo:${GithubRepo}")
$immutable = gh api "repos/$GithubRepo/actions/oidc/customization/sub" --jq .sub_claim_prefix 2>$null
if ($immutable -and $immutable -ne $prefixes[0]) { $prefixes += $immutable }
$subjects = foreach ($p in $prefixes) { "${p}:ref:refs/heads/main", "${p}:pull_request", "${p}:environment:destroy" }
foreach ($subject in $subjects) {
  $name = ($subject -replace '[^a-zA-Z0-9]', '-').Trim('-')
  $cred = @{ name = $name; issuer = 'https://token.actions.githubusercontent.com'; subject = $subject; audiences = @('api://AzureADTokenExchange') }
  az ad app federated-credential create --id $appId --parameters "@$(Write-Json $cred)" | Out-Null
}

# 4. Roles --------------------------------------------------------------------------------------------
$scope = "/subscriptions/$SubscriptionId"
$saId = az storage account show --name $sa --resource-group $rg --query id -o tsv
Start-Sleep 20 # let the service principal replicate
az role assignment create --assignee $appId --role 'Contributor' --scope $scope | Out-Null
az role assignment create --assignee $appId --role 'User Access Administrator' --scope $scope | Out-Null   # Terraform creates role assignments
az role assignment create --assignee $appId --role 'Storage Blob Data Contributor' --scope $saId | Out-Null # state access via Entra ID

Write-Host "`nSet these GitHub repository VARIABLES (Settings > Secrets and variables > Actions > Variables):"
Write-Host "  AZURE_CLIENT_ID       = $appId"
Write-Host "  AZURE_TENANT_ID       = $tenantId"
Write-Host "  AZURE_SUBSCRIPTION_ID = $SubscriptionId"
Write-Host "  TFSTATE_RG            = $rg"
Write-Host "  TFSTATE_SA            = $sa"
