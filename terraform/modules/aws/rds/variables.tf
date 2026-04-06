variable "project" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "db_subnet_group_name" {
  type = string
}

variable "db_name" {
  type = string
}

variable "db_username" {
  type      = string
  sensitive = true
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "db_instance_class" {
  type = string
}

variable "backup_retention_period" {
  description = "Backup retention period in days; must be >0 to keep binary logging enabled for replication."
  type        = number
  default     = 1

  validation {
    condition     = var.backup_retention_period >= 1
    error_message = "backup_retention_period must be at least 1 day to keep binary logging enabled."
  }
}

variable "db_engine_version" {
  description = "Optional MySQL engine version (e.g. 8.0.37) to pin for source/target compatibility."
  type        = string
  default     = null
}

variable "auto_minor_version_upgrade" {
  description = "Whether to allow automatic minor version upgrades."
  type        = bool
  default     = false
}

variable "create_db_parameter_group" {
  description = "Whether to create a DB parameter group with binlog settings for migration."
  type        = bool
  default     = true
}

variable "db_parameter_group_family" {
  description = "Parameter group family (e.g. mysql8.0)."
  type        = string
  default     = "mysql8.0"
}

variable "db_binlog_format" {
  description = "Binary log format for migration (ROW is recommended)."
  type        = string
  default     = "ROW"
}

variable "db_binlog_row_image" {
  description = "Row image format for binlog (FULL is safest for replication)."
  type        = string
  default     = "FULL"
}

variable "allowed_sg_ids" {
  description = "Map of SG IDs that can access RDS"
  type        = map(string)
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks that can access RDS (used for cross-network sources like GCP DMS)."
  type        = list(string)
  default     = []
}

variable "db_parameter_group_name" {
  description = "Optional DB parameter group name to attach to the instance."
  type        = string
  default     = null
}
