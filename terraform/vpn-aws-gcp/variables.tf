variable "aws_region" {
  description = "AWS region for the VPN resources."
  type        = string
  default     = "ap-northeast-2"
}

variable "aws_bgp_asn" {
  description = "BGP ASN for the AWS VPN gateway."
  type        = number
  default     = 65001
}

variable "gcp_bgp_asn" {
  description = "Optional override for the GCP Cloud Router ASN; defaults to the core router ASN."
  type        = number
  default     = null
}

variable "vpn_name_prefix" {
  description = "Prefix for VPN resource names."
  type        = string
  default     = "aws-gcp"
}

variable "aws_core_state_bucket" {
  description = "S3 bucket holding the AWS core Terraform state."
  type        = string
  default     = "petcl-tfstate"
}

variable "aws_core_state_key" {
  description = "S3 key for the AWS core Terraform state."
  type        = string
  default     = "aws/seoul/core/terraform.tfstate"
}

variable "gcp_core_state_bucket" {
  description = "GCS bucket holding the GCP core Terraform state."
  type        = string
  default     = "petcl-tfstate"
}

variable "gcp_core_state_prefix" {
  description = "GCS prefix for the GCP core Terraform state."
  type        = string
  default     = "gcp/seoul"
}

variable "aws_route_table_ids" {
  description = "Optional list of AWS route table IDs to propagate VPN routes into."
  type        = list(string)
  default     = []
}
