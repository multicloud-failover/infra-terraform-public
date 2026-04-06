locals {
  external_dns_role_name   = coalesce(var.external_dns_role_name, "${local.name_prefix}-external-dns")
  external_dns_policy_name = coalesce(var.external_dns_policy_name, "${local.name_prefix}-external-dns")
  external_dns_oidc_host   = replace(module.eks.cluster_oidc_issuer_url, "https://", "")
}

locals {
  external_dns_zone_arns = (
    length(var.external_dns_hosted_zone_ids) > 0
    ? [for zone_id in var.external_dns_hosted_zone_ids : "arn:aws:route53:::hostedzone/${zone_id}"]
    : ["arn:aws:route53:::hostedzone/*"]
  )
}

data "aws_iam_policy_document" "external_dns_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.external_dns_oidc_host}:sub"
      values   = ["system:serviceaccount:${var.external_dns_namespace}:${var.external_dns_service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.external_dns_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "external_dns" {
  statement {
    effect    = "Allow"
    actions   = ["route53:ChangeResourceRecordSets"]
    resources = local.external_dns_zone_arns
  }

  statement {
    effect = "Allow"
    actions = [
      "route53:ListHostedZones",
      "route53:ListResourceRecordSets",
      "route53:ListTagsForResources",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "external_dns" {
  name               = local.external_dns_role_name
  assume_role_policy = data.aws_iam_policy_document.external_dns_assume.json

  tags = {
    Project = var.project
  }
}

resource "aws_iam_policy" "external_dns" {
  name        = local.external_dns_policy_name
  description = "IRSA policy for ExternalDNS"
  policy      = data.aws_iam_policy_document.external_dns.json
}

resource "aws_iam_role_policy_attachment" "external_dns" {
  role       = aws_iam_role.external_dns.name
  policy_arn = aws_iam_policy.external_dns.arn
}
