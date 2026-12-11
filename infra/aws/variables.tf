variable "name_prefix" {
  type    = string
  default = "apiary" # must match the Azure stack
}

variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "azure_subscription_id" {
  type = string
}

# Location of the Azure stack's remote state (see scripts/bootstrap-azure.ps1 output).
variable "azure_state_resource_group" {
  type = string
}

variable "azure_state_storage_account" {
  type = string
}

variable "azure_state_container" {
  type    = string
  default = "tfstate"
}

variable "azure_state_key" {
  type    = string
  default = "azure.tfstate"
}
