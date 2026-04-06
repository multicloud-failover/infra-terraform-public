variable "project" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "aws_region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_id" {
  type = string
}

variable "ec2_allowed_ssh_cidrs" {
  type = list(string)
}

variable "ec2_key_name" {
  description = "Name of an existing EC2 key pair to use."
  type        = string
}

variable "ec2_instance_type" {
  type = string
}

variable "ec2_ubuntu_version" {
  type = string
}

variable "eks_cluster_name" {
  description = "EKS cluster name to be written into kubeconfig."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository in owner/name form used to register the runner."
  type        = string
}

variable "github_runner_label" {
  description = "Label to register on the GitHub Actions runner."
  type        = string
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
  description = "Secrets Manager secret name or ARN storing the GitHub App private key PEM."
  type        = string
  sensitive   = true
}

variable "rds_instance_identifier" {
  description = "Optional RDS instance identifier for configuring binlog retention."
  type        = string
  default     = ""
}

variable "db_password_secret_id" {
  description = "Optional Secrets Manager secret name/ARN for the RDS master password."
  type        = string
  default     = ""
  sensitive   = true
}

variable "db_binlog_retention_hours" {
  description = "Hours to retain MySQL binlogs on RDS (set via mysql.rds_set_configuration)."
  type        = number
  default     = 24
}
