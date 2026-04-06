locals {
  # EKS cluster name derived from name_prefix
  eks_cluster_name = "${var.name_prefix}-eks-cluster"

  # 10.CR.0.0/16
  cr_octet = var.cloud_index * 10 + var.region_index

  # ex) {"a"=1, "b"=2, "c"=3}
  az_index_map = {
    for idx, suf in var.az_suffixes :
    suf => idx + 1
  }

  # ["ap-northeast-2a", "ap-northeast-2b", "ap-northeast-2c"]
  azs = [
    for suf in var.az_suffixes :
    "${var.region_name}${suf}"
  ]

  # Keep public/db /24s in their original ranges; assign larger /20s to app per AZ.
  # app_subnets: 10.CR.64.0/20, 10.CR.80.0/20, 10.CR.96.0/20, 10.CR.112.0/20
  tier_index = {
    public = 1
    db     = 3
  }

  app_base_octet = 64

  public_subnets = [
    for suf in var.az_suffixes :
    format(
      "10.%d.%d.0/24",
      local.cr_octet,
      local.az_index_map[suf] * 10 + local.tier_index.public
    )
  ]

  app_subnets = [
    for suf in var.az_suffixes :
    format(
      "10.%d.%d.0/20",
      local.cr_octet,
      local.app_base_octet + (local.az_index_map[suf] - 1) * 16
    )
  ]

  db_subnets = [
    for suf in var.az_suffixes :
    format(
      "10.%d.%d.0/24",
      local.cr_octet,
      local.az_index_map[suf] * 10 + local.tier_index.db
    )
  ]
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.5"

  name = "${var.name_prefix}-vpc"
  cidr = format("10.%d.0.0/16", local.cr_octet)

  public_subnet_names = [
    for idx, _ in local.public_subnets :
    "${var.name_prefix}-sb-pub-${idx + 1}"
  ]

  private_subnet_names = [
    for idx, _ in local.app_subnets :
    "${var.name_prefix}-sb-pri-${idx + 1}"
  ]

  database_subnet_names = [
    for idx, _ in local.db_subnets :
    "${var.name_prefix}-sb-db-${idx + 1}"
  ]

  azs              = local.azs
  public_subnets   = local.public_subnets
  private_subnets  = local.app_subnets
  database_subnets = local.db_subnets

  enable_nat_gateway     = true
  single_nat_gateway     = false
  one_nat_gateway_per_az = true

  enable_dns_hostnames = true
  enable_dns_support   = true

  # Tag VPC & subnets for this EKS cluster
  tags = {
    "kubernetes.io/cluster/${local.eks_cluster_name}" = "shared"
  }

  public_subnet_tags = {
    "kubernetes.io/role/elb"                          = "1"
    "kubernetes.io/cluster/${local.eks_cluster_name}" = "shared"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"                 = "1"
    "kubernetes.io/cluster/${local.eks_cluster_name}" = "shared"
    # Enables Karpenter subnet discovery
    "karpenter.sh/discovery" = local.eks_cluster_name
  }
}
