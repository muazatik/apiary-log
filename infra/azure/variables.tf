variable "subscription_id" {
  type        = string
  description = "Azure subscription to deploy into."
}

variable "name_prefix" {
  type    = string
  default = "apiary"
}

variable "location" {
  type    = string
  default = "westeurope"
}

variable "swa_location" {
  type        = string
  default     = "westeurope"
  description = "Static Web Apps is only available in a few regions (westeurope, centralus, eastus2, eastasia, westus2)."
}

variable "entra_client_id" {
  type        = string
  description = "Client ID of the sign-in app registration created by scripts/bootstrap-entra.ps1 (public value)."
}

variable "aws_federation_audience" {
  type        = string
  description = "Identifier URI of the 'aws federation' app registration (created by scripts/bootstrap-entra.ps1)."
}

variable "aws_account_id" {
  type        = string
  description = "AWS account that hosts the photo bucket and Lambda (used to build the role ARN and bucket name)."
}

variable "aws_region" {
  type    = string
  default = "eu-north-1"
}

variable "api_image" {
  type        = string
  description = "Container image of the API, e.g. ghcr.io/<owner>/<repo>-api:<sha> (public package)."
}

variable "cosmos_location" {
  type        = string
  default     = "swedencentral"
  description = "Cosmos DB region. Separate from var.location because capacity for new accounts is region-limited (North Europe was out of capacity)."
}
