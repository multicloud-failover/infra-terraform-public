locals {
  external_secrets_role_name   = coalesce(var.external_secrets_role_name, "${local.name_prefix}-external-secrets")
  external_secrets_policy_name = coalesce(var.external_secrets_policy_name, "${local.name_prefix}-external-secrets")
  external_secrets_oidc_host   = replace(module.eks.cluster_oidc_issuer_url, "https://", "")
}

locals {
  external_secrets_param_path = can(regex("^arn:aws:ssm:", var.db_username_param)) ? null : (startswith(var.db_username_param, "/") ? var.db_username_param : "/${var.db_username_param}")
  external_secrets_param_arn  = can(regex("^arn:aws:ssm:", var.db_username_param)) ? var.db_username_param : "arn:aws:ssm:${var.aws_region}:${var.account_id}:parameter${local.external_secrets_param_path}"
}

locals {
  external_secrets_db_secret_ref    = local.db_password_secret_ref
  external_secrets_db_secret_is_arn = can(regex("^arn:aws:secretsmanager:", local.external_secrets_db_secret_ref))
}

data "aws_secretsmanager_secret" "external_secrets_db_by_arn" {
  count = local.external_secrets_db_secret_ref != "" && local.external_secrets_db_secret_is_arn ? 1 : 0
  arn   = local.external_secrets_db_secret_ref
}

data "aws_secretsmanager_secret" "external_secrets_db_by_name" {
  count = local.external_secrets_db_secret_ref != "" && !local.external_secrets_db_secret_is_arn ? 1 : 0
  name  = local.external_secrets_db_secret_ref
}

locals {
  external_secrets_db_secret_arn = local.external_secrets_db_secret_ref == "" ? null : (
    local.external_secrets_db_secret_is_arn
    ? data.aws_secretsmanager_secret.external_secrets_db_by_arn[0].arn
    : data.aws_secretsmanager_secret.external_secrets_db_by_name[0].arn
  )

  external_secrets_secret_arns = compact(concat(
    [local.external_secrets_db_secret_arn],
    var.external_secrets_additional_secret_arns
  ))

  external_secrets_param_arns = compact(concat(
    [local.external_secrets_param_arn],
    var.external_secrets_additional_param_arns
  ))
}

data "aws_iam_policy_document" "external_secrets_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.external_secrets_oidc_host}:sub"
      values   = ["system:serviceaccount:${var.external_secrets_namespace}:${var.external_secrets_service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.external_secrets_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "external_secrets" {
  dynamic "statement" {
    for_each = length(local.external_secrets_secret_arns) > 0 ? [1] : []
    content {
      effect    = "Allow"
      actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      resources = local.external_secrets_secret_arns
    }
  }

  dynamic "statement" {
    for_each = length(local.external_secrets_param_arns) > 0 ? [1] : []
    content {
      effect    = "Allow"
      actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
      resources = local.external_secrets_param_arns
    }
  }

  dynamic "statement" {
    for_each = length(var.external_secrets_kms_key_arns) > 0 ? [1] : []
    content {
      effect    = "Allow"
      actions   = ["kms:Decrypt"]
      resources = var.external_secrets_kms_key_arns
    }
  }
}

resource "aws_iam_role" "external_secrets" {
  name               = local.external_secrets_role_name
  assume_role_policy = data.aws_iam_policy_document.external_secrets_assume.json

  tags = {
    Project = var.project
  }
}

resource "aws_iam_policy" "external_secrets" {
  name        = local.external_secrets_policy_name
  description = "IRSA policy for External Secrets Operator"
  policy      = data.aws_iam_policy_document.external_secrets.json
}

resource "aws_iam_role_policy_attachment" "external_secrets" {
  role       = aws_iam_role.external_secrets.name
  policy_arn = aws_iam_policy.external_secrets.arn
}
