variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "Region for the instance (used for defaults like gcloud config)."
  type        = string
}

variable "gke_cluster_name" {
  description = "GKE cluster name to fetch kubeconfig for on boot (optional)."
  type        = string
  default     = ""
}

variable "kubeconfig_users" {
  description = "Comma-separated list of users to receive kubeconfig on boot."
  type        = string
  default     = "root,runner"
}

variable "zone" {
  description = "Zone where the management instance will run (e.g. asia-northeast3-a)."
  type        = string
}

variable "name" {
  description = "Instance name (e.g. petcl-mgmt)."
  type        = string
}

variable "machine_type" {
  description = "Machine type for the management VM."
  type        = string
}

variable "network_self_link" {
  description = "Self link of the VPC network."
  type        = string
}

variable "subnetwork_self_link" {
  description = "Self link of the subnetwork to attach the instance."
  type        = string
}

variable "ssh_allowed_cidrs" {
  description = "CIDRs allowed to SSH to the management VM."
  type        = list(string)
}

variable "service_account_id" {
  description = "Service account ID (without domain) for the management VM."
  type        = string
  default     = "petcl-mgmt-sa"
}

variable "service_account_roles" {
  description = "Roles to bind to the management service account."
  type        = list(string)
  default     = ["roles/editor"]
}

variable "ubuntu_image_family" {
  description = "Ubuntu image family to use for the VM (e.g. ubuntu-2404-lts-amd64 or ubuntu-2404-lts-arm64)."
  type        = string
  default     = "ubuntu-2404-lts-amd64"
}

variable "ubuntu_image_project" {
  description = "Project that hosts the Ubuntu images."
  type        = string
  default     = "ubuntu-os-cloud"
}

variable "ubuntu_image_self_link" {
  description = "Optional full self_link of the Ubuntu image to use; when set, the data lookup is skipped."
  type        = string
  default     = ""
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB."
  type        = number
  default     = 30
}

variable "github_repo" {
  description = "GitHub repository in owner/name form used to register the runner."
  type        = string
}

variable "github_runner_label" {
  description = "Label to register on the GitHub Actions runner."
  type        = string
  default     = "gcp,platform"
}

variable "github_runner_version" {
  description = "Version of the GitHub Actions runner binary to install."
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
}

variable "github_app_installation_id" {
  description = "GitHub App installation ID."
  type        = string
}

variable "github_app_private_key_secret_id" {
  description = "Secret Manager secret ID storing the GitHub App private key PEM."
  type        = string
  sensitive   = true
}
