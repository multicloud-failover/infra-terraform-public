# ------------------------------
# Locals
# ------------------------------

locals {
  cluster_name = "${var.name_prefix}-eks-cluster"
}

# ------------------------------
# Data
# ------------------------------

data "aws_eks_cluster" "eks_cluster" {
  name       = local.cluster_name
  depends_on = [module.eks]
}

# OIDC provider for IRSA (module.eks already created it if enable_irsa is true)
data "aws_iam_openid_connect_provider" "eks" {
  url = data.aws_eks_cluster.eks_cluster.identity[0].oidc[0].issuer
}

# Official AWS Load Balancer Controller IAM policy JSON
data "http" "aws_lb_controller_policy" {
  # Pinned version to avoid surprises; adjust if you want a newer controller
  url = "https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/${var.aws_lb_controller_policy_version}/docs/install/iam_policy.json"
}

resource "aws_iam_policy" "aws_lb_controller" {
  name   = "${var.name_prefix}-AWSLoadBalancerControllerIAMPolicy"
  policy = data.http.aws_lb_controller_policy.response_body
}

# Trust policy for IRSA: kube-system:aws-load-balancer-controller
data "aws_iam_policy_document" "aws_lb_controller_assume_role" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    effect  = "Allow"

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.eks.arn]
    }

    condition {
      test = "StringEquals"
      # e.g. oidc.eks.ap-northeast-2.amazonaws.com/id/XXX:sub
      variable = "${replace(data.aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values   = ["system:serviceaccount:kube-system:aws-load-balancer-controller"]
    }
  }
}

resource "aws_iam_role" "aws_lb_controller" {
  name               = "${var.name_prefix}-aws-load-balancer-controller"
  assume_role_policy = data.aws_iam_policy_document.aws_lb_controller_assume_role.json
}

resource "aws_iam_role_policy_attachment" "aws_lb_controller_attach" {
  role       = aws_iam_role.aws_lb_controller.name
  policy_arn = aws_iam_policy.aws_lb_controller.arn
}


# ------------------------------
# Security Group
# ------------------------------

resource "aws_vpc_security_group_ingress_rule" "eks_api_from_mgmt" {
  security_group_id            = data.aws_eks_cluster.eks_cluster.vpc_config[0].cluster_security_group_id
  referenced_security_group_id = var.management_ec2_security_group_id

  description = "Allow management EC2 SG to access EKS API"
  ip_protocol = "tcp"
  from_port   = 443
  to_port     = 443
}

# ------------------------------
# EKS (terraform-aws-eks module)
# ------------------------------

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = local.cluster_name
  kubernetes_version = var.cluster_version
  enable_irsa        = true

  vpc_id = var.vpc_id

  subnet_ids               = var.private_subnet_ids
  control_plane_subnet_ids = var.private_subnet_ids

  endpoint_public_access  = false
  endpoint_private_access = true

  enable_cluster_creator_admin_permissions = var.enable_cluster_creator_admin_permissions

  # Tag the shared node security group for Karpenter discovery
  node_security_group_tags = {
    "karpenter.sh/discovery" = local.cluster_name
  }

  addons = {
    coredns = {
      configuration_values = jsonencode({
        tolerations = [
          {
            key      = "workload"
            operator = "Equal"
            value    = "core"
            effect   = "NoSchedule"
          }
        ]
      })
    }
    kube-proxy             = {}
    eks-pod-identity-agent = { before_compute = true }
    vpc-cni                = { before_compute = true }
  }

  # ---------------------------
  # Managed nodegroup(s)
  # ---------------------------
  eks_managed_node_groups = {
    # Core node group kept small for system/core workloads
    core = {
      name = "${var.name_prefix}-ng-core"

      ami_type       = "AL2023_x86_64_STANDARD"
      instance_types = [var.core_node_instance_type]

      min_size     = var.core_node_min_size
      max_size     = var.core_node_max_size
      desired_size = var.core_node_desired_size

      labels = {
        workload = "core"
      }

      taints = {
        core = {
          key    = "workload"
          value  = "core"
          effect = "NO_SCHEDULE"
        }
      }

    }
  }

  # EKS access entries (IAM → Kubernetes access)
  access_entries = var.access_entries
}
