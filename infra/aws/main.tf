terraform {
  required_version = ">= 1.10"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.81" } # >= 5.81: thumbprint_list is optional on the OIDC provider
    archive = { source = "hashicorp/archive", version = "~> 2.6" }
  }
  # Remote state in an S3 bucket created by scripts/bootstrap-aws.ps1 (native S3 locking).
  backend "s3" {}
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = { project = var.name_prefix, managed_by = "terraform" }
  }
}

data "aws_caller_identity" "current" {}

# The Azure stack is applied first; this stack consumes its outputs.
data "terraform_remote_state" "azure" {
  backend = "azurerm"
  config = {
    resource_group_name  = var.azure_state_resource_group
    storage_account_name = var.azure_state_storage_account
    container_name       = var.azure_state_container
    key                  = var.azure_state_key
    use_azuread_auth     = true
    subscription_id      = var.azure_subscription_id
  }
}

locals {
  az          = data.terraform_remote_state.azure.outputs
  bucket_name = "${var.name_prefix}-photos-${data.aws_caller_identity.current.account_id}"
  oidc_host   = "sts.windows.net/${local.az.tenant_id}/"
}

# ---------------------------------------------------------------- Object storage (private)
resource "aws_s3_bucket" "photos" {
  bucket        = local.bucket_name
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "photos" {
  bucket                  = aws_s3_bucket.photos.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_cors_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  cors_rule {
    allowed_origins = [local.az.web_url, "http://localhost:5500"]
    allowed_methods = ["PUT", "GET"]
    allowed_headers = ["*"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

data "aws_iam_policy_document" "bucket_tls_only" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.photos.arn, "${aws_s3_bucket.photos.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "photos" {
  bucket     = aws_s3_bucket.photos.id
  policy     = data.aws_iam_policy_document.bucket_tls_only.json
  depends_on = [aws_s3_bucket_public_access_block.photos]
}

# ---------------------------------------------------------------- Secrets Manager
resource "aws_secretsmanager_secret" "webhook" {
  name                    = "${var.name_prefix}/webhook-secret"
  description             = "HMAC secret for the Lambda -> Azure API callback (value originates from the Azure Key Vault stack)."
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "webhook" {
  secret_id     = aws_secretsmanager_secret.webhook.id
  secret_string = local.az.webhook_secret
}

# ---------------------------------------------------------------- Serverless function (S3 event)
data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = "${path.module}/../../lambda/photo-processor"
  output_path = "${path.module}/.build/photo-processor.zip"
  excludes    = ["index.test.mjs", "package.json"]
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name_prefix}-photo-processor"
  retention_in_days = 7
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.name_prefix}-photo-processor"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "lambda" {
  statement {
    actions   = ["s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.photos.arn}/uploads/*"]
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.webhook.arn]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

resource "aws_lambda_function" "photo_processor" {
  function_name    = "${var.name_prefix}-photo-processor"
  role             = aws_iam_role.lambda.arn
  runtime          = "nodejs22.x"
  handler          = "index.handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 30
  memory_size      = 256

  environment {
    variables = {
      API_BASE_URL       = local.az.api_url
      WEBHOOK_SECRET_ARN = aws_secretsmanager_secret.webhook.arn # only the ARN; the value is fetched at runtime
    }
  }
  depends_on = [aws_cloudwatch_log_group.lambda, aws_iam_role_policy.lambda]
}

resource "aws_lambda_permission" "s3" {
  statement_id   = "AllowS3Invoke"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.photo_processor.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.photos.arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket_notification" "photos" {
  bucket = aws_s3_bucket.photos.id
  lambda_function {
    lambda_function_arn = aws_lambda_function.photo_processor.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "uploads/"
  }
  depends_on = [aws_lambda_permission.s3]
}

# ---------------------------------------------------------------- Cross-cloud trust (Azure -> AWS)
# The API's Azure managed identity presents an Entra-issued token (audience = the "aws federation"
# app registration); AWS exchanges it for short-lived credentials limited to the bucket. Only that
# managed identity (`sub`) is trusted. No AWS access keys exist.
resource "aws_iam_openid_connect_provider" "entra" {
  url            = "https://${local.oidc_host}"
  client_id_list = [local.az.aws_federation_audience]
}

data "aws_iam_policy_document" "api_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.entra.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = [local.az.aws_federation_audience]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = [local.az.api_identity_principal_id]
    }
  }
}

resource "aws_iam_role" "api" {
  name                 = "${var.name_prefix}-api-s3" # the Azure stack builds this ARN from the same name
  assume_role_policy   = data.aws_iam_policy_document.api_assume.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "api" {
  statement {
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.photos.arn}/uploads/*"]
  }
}

resource "aws_iam_role_policy" "api" {
  role   = aws_iam_role.api.id
  policy = data.aws_iam_policy_document.api.json
}
