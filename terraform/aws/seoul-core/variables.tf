variable "project" {
  description = "Short project code used for tagging and resource names."
  type        = string
}

variable "account_id" {
  description = "AWS account ID hosting this stack."
  type        = string
}

variable "aws_region" {
  description = "AWS region for this deployment."
  type        = string
  default     = "ap-northeast-2"
}

variable "region_alias" {
  description = "Short alias for the region, e.g. apne2."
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

variable "az_suffixes" {
  description = "AZ suffixes (e.g. ['a','c']) used to derive subnet CIDRs."
  type        = list(string)
}

variable "ec2_key_name" {
  description = "Name of an existing EC2 key pair to attach to the management EC2."
  type        = string
}

variable "ec2_instance_type" {
  description = "Instance type for the management EC2."
  type        = string
}

variable "ec2_ubuntu_version" {
  description = "Ubuntu version used for the management AMI lookup (e.g. 24.04)."
  type        = string
}

variable "ec2_allowed_ssh_cidrs" {
  description = "List of CIDR blocks allowed to SSH into the management EC2."
  type        = list(string)
}

variable "db_name" {
  description = "Database name for RDS MySQL."
  type        = string
}

variable "db_username" {
  description = "Database master username."
  type        = string
  sensitive   = true
}

variable "db_password" {
  description = "Optional plaintext DB master password. If db_password_secret_id is empty and this value contains '/', it is treated as a Secrets Manager secret name."
  type        = string
  sensitive   = true
  default     = ""
}

variable "db_password_secret_id" {
  description = "Secrets Manager secret name or ARN storing the DB master password as SecretString."
  type        = string
  sensitive   = true
  default     = "petcl/db/password"

  validation {
    condition     = var.db_password != "" || trimspace(var.db_password_secret_id) != ""
    error_message = "Set db_password or db_password_secret_id to provide the DB password."
  }
}

variable "db_username_param" {
  description = "SSM Parameter name or ARN storing the DB master username."
  type        = string
  default     = "/petcl/db/username"
}

variable "external_secrets_namespace" {
  description = "Kubernetes namespace for External Secrets Operator."
  type        = string
  default     = "external-secrets"
}

variable "external_secrets_service_account" {
  description = "Service account name for External Secrets Operator."
  type        = string
  default     = "external-secrets"
}

variable "external_secrets_role_name" {
  description = "IAM role name for External Secrets IRSA. Defaults to <project>-<region>-external-secrets."
  type        = string
  default     = null
}

variable "external_secrets_policy_name" {
  description = "IAM policy name for External Secrets. Defaults to <project>-<region>-external-secrets."
  type        = string
  default     = null
}

variable "external_secrets_additional_secret_arns" {
  description = "Additional Secrets Manager ARNs External Secrets is allowed to read."
  type        = list(string)
  default     = []
}

variable "external_secrets_additional_param_arns" {
  description = "Additional SSM Parameter Store ARNs External Secrets is allowed to read."
  type        = list(string)
  default     = []
}

variable "external_secrets_kms_key_arns" {
  description = "Optional KMS key ARNs to allow decrypt for External Secrets."
  type        = list(string)
  default     = []
}

variable "external_dns_namespace" {
  description = "Kubernetes namespace for ExternalDNS."
  type        = string
  default     = "kube-system"
}

variable "external_dns_service_account" {
  description = "Service account name for ExternalDNS."
  type        = string
  default     = "external-dns"
}

variable "external_dns_role_name" {
  description = "IAM role name for ExternalDNS IRSA. Defaults to <project>-<region>-external-dns."
  type        = string
  default     = null
}

variable "external_dns_policy_name" {
  description = "IAM policy name for ExternalDNS. Defaults to <project>-<region>-external-dns."
  type        = string
  default     = null
}

variable "external_dns_hosted_zone_ids" {
  description = "Route 53 hosted zone IDs ExternalDNS is allowed to update. Empty means all zones."
  type        = list(string)
  default     = []
}

variable "db_instance_class" {
  description = "RDS instance class (e.g. db.t3.micro)."
  type        = string
}

variable "db_engine_version" {
  description = "Optional MySQL engine version to pin for source/target compatibility."
  type        = string
  default     = null
}

variable "rds_backup_retention_period" {
  description = "Backup retention period in days; must be >0 to keep binary logging enabled."
  type        = number
  default     = 1

  validation {
    condition     = var.rds_backup_retention_period >= 1
    error_message = "rds_backup_retention_period must be at least 1 day to keep binary logging enabled."
  }
}

variable "rds_binlog_retention_hours" {
  description = "Binlog retention hours for RDS MySQL (set via mysql.rds_set_configuration)."
  type        = number
  default     = 24

  validation {
    condition     = var.rds_binlog_retention_hours >= 1 && var.rds_binlog_retention_hours <= 168
    error_message = "rds_binlog_retention_hours must be between 1 and 168."
  }
}

variable "rds_auto_minor_version_upgrade" {
  description = "Whether to allow automatic minor version upgrades on the RDS instance."
  type        = bool
  default     = false
}

variable "rds_allowed_cidr_blocks" {
  description = "CIDR blocks allowed to access RDS (e.g., GCP DMS PSA range)."
  type        = list(string)
  default     = ["10.200.0.0/16"]
}

variable "eks_cluster_version" {
  description = "EKS control plane version."
  type        = string
}

variable "core_node_instance_type" {
  description = "Instance type for the core managed node group."
  type        = string
  default     = "t3.medium"
}

variable "core_node_min_size" {
  description = "Minimum size for the core managed node group."
  type        = number
  default     = 2
}

variable "core_node_max_size" {
  description = "Maximum size for the core managed node group."
  type        = number
  default     = 3
}

variable "core_node_desired_size" {
  description = "Desired size for the core managed node group."
  type        = number
  default     = 2
}

variable "aws_lb_controller_policy_version" {
  description = "AWS Load Balancer Controller policy version (matches controller app version, e.g. v2.17.0)."
  type        = string
  default     = "v2.17.0"
}

variable "karpenter_controller_role_name" {
  description = "IAM role name for the Karpenter controller (IRSA)."
  type        = string
  default     = null
}

variable "karpenter_node_role_name" {
  description = "IAM role name assigned to nodes launched by Karpenter."
  type        = string
  default     = null
}

variable "karpenter_queue_name" {
  description = "SQS queue name used by Karpenter for interruption handling."
  type        = string
  default     = null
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
  description = "Label assigned to the management EC2 GitHub runner."
  type        = string
  default     = "aws-default,aws-platform"
}

variable "github_runner_version" {
  description = "GitHub Actions runner version to install on the management EC2 instance."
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
  description = "Secrets Manager secret name or ARN storing the GitHub App private key PEM."
  type        = string
  sensitive   = true

  validation {
    condition     = trimspace(var.github_app_private_key_secret_id) != ""
    error_message = "github_app_private_key_secret_id cannot be empty."
  }
}
