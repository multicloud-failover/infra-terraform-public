variable "project" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "cluster_version" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "account_id" {
  type = string
}

variable "management_ec2_security_group_id" {
  type = string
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

variable "access_entries" {
  description = "EKS access entries map"
  type        = any
  default     = {}
}

variable "enable_cluster_creator_admin_permissions" {
  description = "Whether to let the module create the cluster-creator access entry."
  type        = bool
  default     = true
}

variable "aws_lb_controller_policy_version" {
  description = "AWS Load Balancer Controller policy version (matches controller app version, e.g. v2.17.0)."
  type        = string
  default     = "v2.17.0"
}
