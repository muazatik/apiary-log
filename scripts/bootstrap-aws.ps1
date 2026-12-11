<#
  One-time, manual bootstrap for AWS. Created by hand because Terraform needs them to exist first:
    1. Monthly budget + e-mail alerts (created first)
    2. S3 bucket for the Terraform remote state of the AWS stack
    3. IAM OIDC provider for GitHub + the role GitHub Actions assumes (no access keys)
  Requires: AWS CLI logged in (aws login / aws configure) with administrator access.
#>
param(
  [Parameter(Mandatory)][string]$GithubRepo,   # owner/name
  [Parameter(Mandatory)][string]$AlertEmail,
  [string]$Region = 'eu-north-1',
  [int]$BudgetUsd = 5
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-Json($obj) { $p = New-TemporaryFile; [IO.File]::WriteAllText($p, ($obj | ConvertTo-Json -Depth 10), $utf8); return 'file://' + $p.FullName.Replace('\', '/') }

$account = aws sts get-caller-identity --query Account --output text

# 1. Budget ------------------------------------------------------------------------------------------
$budget = @{ BudgetName = 'apiary-monthly'; BudgetType = 'COST'; TimeUnit = 'MONTHLY'
  BudgetLimit = @{ Amount = "$BudgetUsd"; Unit = 'USD' } }
$notifications = @(50, 100 | ForEach-Object { @{
  Notification = @{ NotificationType = 'ACTUAL'; ComparisonOperator = 'GREATER_THAN'; Threshold = $_; ThresholdType = 'PERCENTAGE' }
  Subscribers  = @(@{ SubscriptionType = 'EMAIL'; Address = $AlertEmail }) } })
$ErrorActionPreference = 'Continue'   # native-command stderr must not abort the script; exit codes are checked explicitly
aws budgets describe-budget --account-id $account --budget-name apiary-monthly *> $null
if ($LASTEXITCODE -ne 0) {
  aws budgets create-budget --account-id $account --budget (Write-Json $budget) --notifications-with-subscribers (Write-Json $notifications)
  if ($LASTEXITCODE -ne 0) { throw 'budget creation failed' }
  Write-Host "Budget of $BudgetUsd USD/month created."
} else { Write-Host 'Budget already exists.' }

# 2. Remote state bucket -----------------------------------------------------------------------------
$bucket = "apiary-tfstate-$account"
if ($Region -eq 'us-east-1') { aws s3api create-bucket --bucket $bucket --region $Region | Out-Null }
else { aws s3api create-bucket --bucket $bucket --region $Region --create-bucket-configuration LocationConstraint=$Region | Out-Null }
aws s3api put-bucket-versioning --bucket $bucket --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket $bucket --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# 3. GitHub OIDC provider + role ---------------------------------------------------------------------
$providerArn = "arn:aws:iam::${account}:oidc-provider/token.actions.githubusercontent.com"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn $providerArn *> $null
if ($LASTEXITCODE -ne 0) {
  aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com | Out-Null
}
# New repos get an immutable-ID subject ("repo:owner@id/name@id:..."); accept both forms.
$prefixes = @("repo:${GithubRepo}")
$immutable = gh api "repos/$GithubRepo/actions/oidc/customization/sub" --jq .sub_claim_prefix 2>$null
if ($immutable -and $immutable -ne $prefixes[0]) { $prefixes += $immutable }
$subjects = @(foreach ($p in $prefixes) { "${p}:ref:refs/heads/main", "${p}:pull_request", "${p}:environment:destroy" })
$trust = @{ Version = '2012-10-17'; Statement = @(@{
  Effect = 'Allow'; Principal = @{ Federated = $providerArn }; Action = 'sts:AssumeRoleWithWebIdentity'
  Condition = @{
    StringEquals = @{ 'token.actions.githubusercontent.com:aud' = 'sts.amazonaws.com' }
    StringLike   = @{ 'token.actions.githubusercontent.com:sub' = $subjects } } }) }
aws iam get-role --role-name apiary-github-ci *> $null
if ($LASTEXITCODE -eq 0) { aws iam update-assume-role-policy --role-name apiary-github-ci --policy-document (Write-Json $trust) }
else { aws iam create-role --role-name apiary-github-ci --assume-role-policy-document (Write-Json $trust) | Out-Null }
# Terraform creates IAM roles and an OIDC provider, so the role needs broad rights. Scope this down in a real project.
aws iam attach-role-policy --role-name apiary-github-ci --policy-arn arn:aws:iam::aws:policy/AdministratorAccess

Write-Host "`nSet these GitHub repository VARIABLES:"
Write-Host "  AWS_ROLE_ARN       = arn:aws:iam::${account}:role/apiary-github-ci"
Write-Host "  AWS_ACCOUNT_ID     = $account"
Write-Host "  AWS_REGION         = $Region"
Write-Host "  TFSTATE_BUCKET_AWS = $bucket"
Write-Host "  GA_MEASUREMENT_ID  = G-XXXXXXXXXX   (from your GA4 web data stream)"
