variable "project" {
  description = "Short project code used for naming and labels."
  type        = string
}

variable "gcp_project_id" {
  description = "Target GCP project ID."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.gcp_project_id))
    error_message = "gcp_project_id must match GCP project ID format (lowercase letters/digits/hyphens, no leading/trailing spaces)."
  }
}

variable "gcp_region" {
  description = "Region for this deployment (e.g. asia-northeast3)."
  type        = string
}

variable "region_alias" {
  description = "Short alias for the region (e.g. an3)."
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
  description = "Suffixes used to generate multiple subnets per tier (e.g. ['a','b'])."
  type        = list(string)

  validation {
    condition     = length(var.zone_suffixes) >= 2
    error_message = "Provide at least two suffixes for HA subnets."
  }
}

variable "gcp_router_asn" {
  description = "BGP ASN for the Cloud Router (shared with VPN later)."
  type        = number
  default     = 64514
}

variable "gke_gateway_api_channel" {
  description = "Gateway API channel for GKE (CHANNEL_STANDARD or CHANNEL_DISABLED)."
  type        = string
  default     = "CHANNEL_STANDARD"
}

variable "enable_private_google_access" {
  description = "Enable Private Google Access on app/db subnets."
  type        = bool
  default     = true
}

variable "service_networking_range_name" {
  description = "Name for the Private Service Access peering range."
  type        = string
  default     = "gcp-services-range"
}

variable "service_networking_cidr" {
  description = "CIDR range for Private Service Access (must not overlap VPC ranges)."
  type        = string
  default     = "10.200.0.0/16"
}

variable "mgmt_machine_type" {
  description = "Machine type for the management VM (choose similar size to the AWS mgmt EC2)."
  type        = string
}

variable "mgmt_allowed_ssh_cidrs" {
  description = "CIDR blocks allowed to SSH into the management VM."
  type        = list(string)
}

variable "mgmt_instance_name" {
  description = "Optional explicit name for the management VM; leave blank to use the standard prefix."
  type        = string
  default     = ""
}

variable "mgmt_service_account_id" {
  description = "Service account ID (without domain) for the management VM."
  type        = string
  default     = "petcl-mgmt-sa"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.mgmt_service_account_id))
    error_message = "mgmt_service_account_id must be 6-30 chars, lowercase letters/digits/hyphens, no leading/trailing spaces, start with a letter, end with letter/digit."
  }
}

variable "mgmt_service_account_roles" {
  description = "Roles to bind to the management service account."
  type        = list(string)
  default     = ["roles/editor", "roles/parametermanager.admin", "roles/container.admin"]
}

variable "mgmt_boot_disk_size_gb" {
  description = "Boot disk size for the management VM."
  type        = number
  default     = 50
}

variable "github_repo" {
  description = "GitHub repository (owner/name) that will own the self-hosted runner."
  type        = string

  validation {
    condition     = can(regex(".+/.+", var.github_repo))
    error_message = "github_repo must be in owner/name format."
  }
}

variable "github_runner_label" {
  description = "Label assigned to the management VM GitHub runner."
  type        = string
  default     = "gcp-default,gcp-platform"
}

variable "github_runner_version" {
  description = "GitHub Actions runner version to install on the management VM."
  type        = string
}

variable "github_runner_scope" {
  description = "Registration scope for the runner: 'repo' or 'org'."
  type        = string
  default     = "repo"

  validation {
    condition     = contains(["repo", "org"], var.github_runner_scope)
    error_message = "github_runner_scope must be 'repo' or 'org'."
  }
}

variable "github_org" {
  description = "GitHub organization to register the runner under when scope is 'org'."
  type        = string
  default     = ""
}

variable "github_runner_name" {
  description = "Optional runner name to set during registration. Defaults to the instance hostname if empty."
  type        = string
  default     = ""
}

variable "github_app_id" {
  description = "GitHub App ID."
  type        = string

  validation {
    condition     = trimspace(var.github_app_id) != ""
    error_message = "github_app_id cannot be empty."
  }
}

variable "github_app_installation_id" {
  description = "GitHub App installation ID."
  type        = string

  validation {
    condition     = trimspace(var.github_app_installation_id) != ""
    error_message = "github_app_installation_id cannot be empty."
  }
}

variable "github_app_private_key_secret_id" {
  description = "Secret Manager secret ID storing the GitHub App private key PEM."
  type        = string
  sensitive   = true

  validation {
    condition     = trimspace(var.github_app_private_key_secret_id) != ""
    error_message = "github_app_private_key_secret_id cannot be empty."
  }
}

variable "gke_node_machine_type" {
  description = "Machine type for the GKE default node pool."
  type        = string
  default     = "e2-medium"
}

variable "gke_node_disk_size_gb" {
  description = "Disk size (GB) for GKE nodes."
  type        = number
  default     = 20
}

variable "argocd_cert_manager_certificate_id" {
  description = "Full resource ID for the Certificate Manager certificate used by Argo CD (e.g. projects/PROJECT/locations/global/certificates/petclinic)."
  type        = string
  default     = ""

  validation {
    condition     = var.argocd_cert_manager_certificate_id == "" || can(regex("^projects/[a-z][a-z0-9-]{4,28}[a-z0-9]/locations/global/certificates/[a-z][a-z0-9-]{0,62}[a-z0-9]$", var.argocd_cert_manager_certificate_id))
    error_message = "argocd_cert_manager_certificate_id must be a full certificate resource ID (projects/.../locations/global/certificates/...)."
  }
}

variable "argocd_cert_manager_map_name" {
  description = "Certificate Manager certificate map name used by the Argo CD Gateway."
  type        = string
  default     = "petclinic-map"
}

variable "argocd_root_domain" {
  description = "Root DNS domain used for Argo CD certificate map entries."
  type        = string
  default     = "yourcloudless.site"
}

variable "argocd_security_policy_name" {
  description = "Optional explicit Cloud Armor security policy name for Argo CD. Used when argocd_allowed_cidrs is non-empty."
  type        = string
  default     = ""
}

variable "argocd_allowed_cidrs" {
  description = "Trusted source CIDRs allowed to reach the public Argo CD admin surface through Cloud Armor. Empty disables the policy."
  type        = list(string)
  default     = []
}

variable "gke_min_node_count" {
  description = "Minimum (and maximum) node count for the default pool."
  type        = number
  default     = 1
}

variable "gke_max_node_count" {
  description = "Maximum node count for the default pool."
  type        = number
  default     = 1
}

variable "gke_workload_sa_email" {
  description = "GSA email for in-cluster workloads (required for External Secrets)."
  type        = string
  default     = ""
}

variable "external_secrets_namespace" {
  description = "Namespace where External Secrets Operator runs."
  type        = string
  default     = "external-secrets"
}

variable "external_secrets_service_account" {
  description = "Kubernetes service account name for External Secrets Operator."
  type        = string
  default     = "external-secrets"
}
