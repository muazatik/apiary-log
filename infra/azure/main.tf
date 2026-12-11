terraform {
  required_version = ">= 1.10"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
  # Remote state in an Azure Storage container created by scripts/bootstrap-azure.ps1.
  # Settings are passed with `terraform init -backend-config=...` (see backend.hcl.example).
  backend "azurerm" {}
}

provider "azurerm" {
  subscription_id = var.subscription_id
  features {
    key_vault {
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
  }
}

data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  prefix     = var.name_prefix
  suffix     = random_string.suffix.result
  bucket     = "${var.name_prefix}-photos-${var.aws_account_id}"
  aws_role   = "arn:aws:iam::${var.aws_account_id}:role/${var.name_prefix}-api-s3"
  swa_origin = "https://${azurerm_static_web_app.web.default_host_name}"
}

resource "azurerm_resource_group" "main" {
  name     = "rg-${local.prefix}"
  location = var.location
}

# ---------------------------------------------------------------- Front end (free tier)
resource "azurerm_static_web_app" "web" {
  name                = "swa-${local.prefix}-${local.suffix}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.swa_location
  sku_tier            = "Free"
  sku_size            = "Free"
}

# ---------------------------------------------------------------- Identity of the API
resource "azurerm_user_assigned_identity" "api" {
  name                = "id-${local.prefix}-api"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
}

# ---------------------------------------------------------------- Key Vault (secrets)
resource "azurerm_key_vault" "main" {
  name                       = "kv-${local.prefix}-${local.suffix}"
  resource_group_name        = azurerm_resource_group.main.name
  location                   = azurerm_resource_group.main.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false
}

resource "azurerm_role_assignment" "deployer_kv" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_role_assignment" "api_kv" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}

# Shared secret used to authenticate the Lambda -> API callback. It is generated here, kept in
# Key Vault, and copied into AWS Secrets Manager by the AWS stack. It never appears in code.
resource "random_password" "webhook" {
  length  = 48
  special = false
}

resource "azurerm_key_vault_secret" "webhook" {
  name         = "webhook-secret"
  value        = random_password.webhook.result
  key_vault_id = azurerm_key_vault.main.id
  depends_on   = [azurerm_role_assignment.deployer_kv]
}

# ---------------------------------------------------------------- Cosmos DB (free tier)
resource "azurerm_cosmosdb_account" "main" {
  name                         = "cosmos-${local.prefix}-${local.suffix}"
  resource_group_name          = azurerm_resource_group.main.name
  location                     = azurerm_resource_group.main.location
  offer_type                   = "Standard"
  kind                         = "GlobalDocumentDB"
  free_tier_enabled            = true
  local_authentication_enabled = false # data plane only via Entra ID / managed identity

  consistency_policy {
    consistency_level = "Session"
  }
  geo_location {
    location          = azurerm_resource_group.main.location
    failover_priority = 0
  }
}

resource "azurerm_cosmosdb_sql_database" "main" {
  name                = "apiary"
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
  throughput          = 400 # shared by both containers, inside the 1000 RU/s free grant
}

resource "azurerm_cosmosdb_sql_container" "hives" {
  name                  = "hives"
  resource_group_name   = azurerm_resource_group.main.name
  account_name          = azurerm_cosmosdb_account.main.name
  database_name         = azurerm_cosmosdb_sql_database.main.name
  partition_key_paths   = ["/ownerId"]
  partition_key_version = 2
}

resource "azurerm_cosmosdb_sql_container" "inspections" {
  name                  = "inspections"
  resource_group_name   = azurerm_resource_group.main.name
  account_name          = azurerm_cosmosdb_account.main.name
  database_name         = azurerm_cosmosdb_sql_database.main.name
  partition_key_paths   = ["/ownerId"]
  partition_key_version = 2
}

resource "azurerm_cosmosdb_sql_role_assignment" "api" {
  resource_group_name = azurerm_resource_group.main.name
  account_name        = azurerm_cosmosdb_account.main.name
  # Built-in "Cosmos DB Built-in Data Contributor"
  role_definition_id = "${azurerm_cosmosdb_account.main.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002"
  principal_id       = azurerm_user_assigned_identity.api.principal_id
  scope              = azurerm_cosmosdb_account.main.id
}

# ---------------------------------------------------------------- API (Container Apps, scales to zero)
resource "azurerm_container_app_environment" "main" {
  name                = "cae-${local.prefix}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
}

resource "azurerm_container_app" "api" {
  name                         = "ca-${local.prefix}-api"
  resource_group_name          = azurerm_resource_group.main.name
  container_app_environment_id = azurerm_container_app_environment.main.id
  revision_mode                = "Single"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.api.id]
  }

  # Secret is a reference to Key Vault resolved with the managed identity, not a plain value.
  secret {
    name                = "webhook-secret"
    identity            = azurerm_user_assigned_identity.api.id
    key_vault_secret_id = azurerm_key_vault_secret.webhook.versionless_id
  }

  ingress {
    external_enabled = true
    target_port      = 8080
    transport        = "auto"
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0
    max_replicas = 2

    container {
      name   = "api"
      image  = var.api_image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name  = "AZURE_CLIENT_ID"
        value = azurerm_user_assigned_identity.api.client_id
      }
      env {
        name  = "ENTRA_TENANT_ID"
        value = data.azurerm_client_config.current.tenant_id
      }
      env {
        name  = "ENTRA_CLIENT_ID"
        value = var.entra_client_id
      }
      env {
        name  = "COSMOS_ENDPOINT"
        value = azurerm_cosmosdb_account.main.endpoint
      }
      env {
        name  = "AWS_REGION"
        value = var.aws_region
      }
      env {
        name  = "AWS_ROLE_ARN"
        value = local.aws_role
      }
      env {
        name  = "AWS_FEDERATION_AUDIENCE"
        value = var.aws_federation_audience
      }
      env {
        name  = "S3_BUCKET"
        value = local.bucket
      }
      env {
        name  = "ALLOWED_ORIGIN"
        value = local.swa_origin
      }
      env {
        name        = "WEBHOOK_SECRET"
        secret_name = "webhook-secret"
      }
    }
  }

  depends_on = [
    azurerm_role_assignment.api_kv,
    azurerm_cosmosdb_sql_role_assignment.api,
  ]
}
