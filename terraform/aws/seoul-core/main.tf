# -------------------------
# Locals
# -------------------------

locals {
  name_prefix      = "${var.project}-${var.region_alias}"
  eks_cluster_name = "${local.name_prefix}-eks-cluster"
}

locals {
  db_password_secret_ref = trimspace(var.db_password_secret_id) != "" ? var.db_password_secret_id : (can(regex("/", var.db_password)) ? var.db_password : "")
  db_password_plaintext  = trimspace(var.db_password_secret_id) == "" && !can(regex("/", var.db_password)) ? var.db_password : ""
}

data "aws_secretsmanager_secret_version" "db_password" {
  count     = local.db_password_secret_ref != "" ? 1 : 0
  secret_id = local.db_password_secret_ref
}

locals {
  db_password_source = local.db_password_secret_ref != "" ? data.aws_secretsmanager_secret_version.db_password[0].secret_string : local.db_password_plaintext
  # Accept either plaintext or JSON with a "password" field and strip trailing whitespace.
  db_password = sensitive(trimspace(try(jsondecode(local.db_password_source).password, local.db_password_source)))
}

# Identity running Terraform (used to avoid duplicate EKS access entries)
data "aws_caller_identity" "current" {}

locals {
  eks_access_entries = {
    mgmt_ec2 = {
      principal_arn = module.ec2.instance_role_arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }
}

# -------------------------
# Network
# -------------------------

module "net" {
  source = "../../modules/aws/network"

  name_prefix  = local.name_prefix
  region_name  = var.aws_region
  cloud_index  = var.cloud_index
  region_index = var.region_index
  az_suffixes  = var.az_suffixes
  region_alias = var.region_alias
}

# -------------------------
# RDS
# -------------------------

module "rds" {
  source = "../../modules/aws/rds"

  project                    = var.project
  name_prefix                = local.name_prefix
  vpc_id                     = module.net.vpc_id
  db_subnet_group_name       = module.net.db_subnet_group_name
  db_name                    = var.db_name
  db_username                = var.db_username
  db_password                = local.db_password
  db_instance_class          = var.db_instance_class
  db_engine_version          = var.db_engine_version
  backup_retention_period    = var.rds_backup_retention_period
  auto_minor_version_upgrade = var.rds_auto_minor_version_upgrade

  allowed_sg_ids = {
    ec2 = module.ec2.security_group_id
    eks = module.eks.node_security_group_id
  }
  allowed_cidr_blocks = var.rds_allowed_cidr_blocks
}

# -------------------------
# EKS
# -------------------------

module "eks" {
  source = "../../modules/aws/eks"

  project            = var.project
  account_id         = var.account_id
  name_prefix        = local.name_prefix
  vpc_id             = module.net.vpc_id
  cluster_version    = var.eks_cluster_version
  private_subnet_ids = module.net.private_app_subnet_ids

  core_node_instance_type          = var.core_node_instance_type
  aws_lb_controller_policy_version = var.aws_lb_controller_policy_version
  core_node_min_size               = var.core_node_min_size
  core_node_max_size               = var.core_node_max_size
  core_node_desired_size           = var.core_node_desired_size

  management_ec2_security_group_id = module.ec2.security_group_id

  access_entries                           = local.eks_access_entries
  enable_cluster_creator_admin_permissions = false
}

# -------------------------
# EC2
# -------------------------

module "ec2" {
  source = "../../modules/aws/ec2"

  project               = var.project
  name_prefix           = local.name_prefix
  aws_region            = var.aws_region
  vpc_id                = module.net.vpc_id
  public_subnet_id      = module.net.public_subnet_ids[0]
  ec2_allowed_ssh_cidrs = var.ec2_allowed_ssh_cidrs

  ec2_key_name       = var.ec2_key_name
  ec2_instance_type  = var.ec2_instance_type
  ec2_ubuntu_version = var.ec2_ubuntu_version

  eks_cluster_name                 = local.eks_cluster_name
  github_repo                      = var.github_repo
  github_runner_label              = var.github_runner_label
  github_runner_version            = var.github_runner_version
  github_runner_scope              = var.github_runner_scope
  github_org                       = var.github_org
  github_runner_name               = var.github_runner_name
  github_app_id                    = var.github_app_id
  github_app_installation_id       = var.github_app_installation_id
  github_app_private_key_secret_id = var.github_app_private_key_secret_id
  rds_instance_identifier          = "${local.name_prefix}-mysql"
  db_password_secret_id            = var.db_password_secret_id
  db_binlog_retention_hours        = var.rds_binlog_retention_hours
}
