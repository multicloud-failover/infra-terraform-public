variable "project_id" {
  description = "GCP project ID that owns the network resources."
  type        = string
}

variable "region" {
  description = "Region for subnets and regional resources (e.g. asia-northeast3)."
  type        = string
}

variable "name_prefix" {
  description = "Prefix applied to network resource names (e.g. project-region)."
  type        = string
}

variable "cloud_index" {
  description = "Integer used to derive CIDR (10.<cloud>.<region>.0/16) for multi-cloud routing."
  type        = number
}

variable "region_index" {
  description = "Integer used with cloud_index to derive per-region CIDRs."
  type        = number
}

variable "zone_suffixes" {
  description = "Suffixes (e.g. ['a','b']) used to create multiple subnets per tier for HA."
  type        = list(string)

  validation {
    condition     = length(var.zone_suffixes) >= 2
    error_message = "At least two suffixes are recommended for HA subnets."
  }
}

variable "router_asn" {
  description = "BGP ASN for the Cloud Router (also used for HA VPN later)."
  type        = number
  default     = 64514
}

variable "router_advertise_mode" {
  description = "Cloud Router advertise mode (DEFAULT or CUSTOM)."
  type        = string
  default     = "CUSTOM"
}

variable "router_advertised_groups" {
  description = "Advertised route groups for the Cloud Router (e.g., ALL_SUBNETS)."
  type        = list(string)
  default     = ["ALL_SUBNETS"]
}

variable "router_advertised_ip_ranges" {
  description = "Custom IP ranges to advertise from the Cloud Router."
  type        = list(string)
  default     = []
}

variable "enable_private_google_access" {
  description = "Enable Private Google Access on app/db subnets."
  type        = bool
  default     = true
}

variable "app_secondary_ranges" {
  description = "Optional secondary IP ranges for app subnets, keyed by zone suffix."
  type = map(list(object({
    range_name    = string
    ip_cidr_range = string
  })))
  default = {}
}
