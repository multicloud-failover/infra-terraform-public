data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/${var.ec2_ubuntu_version}/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

data "aws_caller_identity" "current" {}
data "aws_secretsmanager_secret" "github_app_private_key" {
  arn  = can(regex("^arn:", var.github_app_private_key_secret_id)) ? var.github_app_private_key_secret_id : null
  name = can(regex("^arn:", var.github_app_private_key_secret_id)) ? null : var.github_app_private_key_secret_id
}

# ------------------------------
# Security Group
# ------------------------------

resource "aws_security_group" "mgmt_sg" {
  name        = "${var.name_prefix}-mgmt-sg"
  description = "Management EC2 access"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.name_prefix}-mgmt-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "mgmt_ssh" {
  for_each = toset(var.ec2_allowed_ssh_cidrs)

  security_group_id = aws_security_group.mgmt_sg.id
  cidr_ipv4         = each.value

  from_port   = 22
  to_port     = 22
  ip_protocol = "tcp"

  description = "SSH from ${each.value}"
}

resource "aws_vpc_security_group_egress_rule" "mgmt_all_out" {
  security_group_id = aws_security_group.mgmt_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

data "aws_key_pair" "selected" {
  key_name = var.ec2_key_name
}

# ------------------------------
# IAM role for management EC2
# ------------------------------

data "aws_iam_policy_document" "mgmt_ec2_trust" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "mgmt_ec2" {
  name               = "${var.name_prefix}-mgmt-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.mgmt_ec2_trust.json
}

data "aws_iam_policy_document" "mgmt_ec2_eks_client" {
  # Minimal permissions for aws eks update-kubeconfig etc.
  statement {
    effect = "Allow"
    actions = [
      "eks:DescribeCluster",
      "eks:ListClusters",
      "eks:DescribeNodegroup",
      "eks:ListNodegroups",
      "sts:GetCallerIdentity"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "mgmt_ec2_eks_client" {
  name   = "${var.name_prefix}-mgmt-eks-client"
  policy = data.aws_iam_policy_document.mgmt_ec2_eks_client.json
}

resource "aws_iam_role_policy_attachment" "mgmt_ec2_eks_client_attach" {
  role       = aws_iam_role.mgmt_ec2.name
  policy_arn = aws_iam_policy.mgmt_ec2_eks_client.arn
}

resource "aws_iam_role_policy_attachment" "mgmt_ec2_admin_attach" {
  role       = aws_iam_role.mgmt_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

data "aws_iam_policy_document" "mgmt_ec2_runner_ssm" {
  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      data.aws_secretsmanager_secret.github_app_private_key.arn
    ]
  }
}

resource "aws_iam_policy" "mgmt_ec2_runner_ssm" {
  name   = "${var.name_prefix}-mgmt-ghrunner-ssm"
  policy = data.aws_iam_policy_document.mgmt_ec2_runner_ssm.json
}

resource "aws_iam_role_policy_attachment" "mgmt_ec2_runner_ssm_attach" {
  role       = aws_iam_role.mgmt_ec2.name
  policy_arn = aws_iam_policy.mgmt_ec2_runner_ssm.arn
}

resource "aws_iam_role_policy_attachment" "mgmt_ec2_ssm_attach" {
  role       = aws_iam_role.mgmt_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "mgmt_ec2" {
  name = "${var.name_prefix}-mgmt-ec2-profile"
  role = aws_iam_role.mgmt_ec2.name
}

# ------------------------------
# EC2
# ------------------------------

resource "aws_instance" "mgmt" {
  ami           = data.aws_ssm_parameter.ubuntu.value
  instance_type = var.ec2_instance_type
  subnet_id     = var.public_subnet_id

  vpc_security_group_ids = [aws_security_group.mgmt_sg.id]
  key_name               = data.aws_key_pair.selected.key_name

  iam_instance_profile = aws_iam_instance_profile.mgmt_ec2.name

  associate_public_ip_address = true

  user_data = templatefile("${path.module}/user_data_mgmt.sh", {
    aws_region                       = var.aws_region
    eks_cluster_name                 = var.eks_cluster_name
    github_repo                      = var.github_repo
    github_runner_label              = var.github_runner_label
    github_runner_version            = var.github_runner_version
    github_runner_scope              = var.github_runner_scope
    github_org                       = var.github_org
    github_runner_name               = var.github_runner_name
    github_app_id                    = var.github_app_id
    github_app_installation_id       = var.github_app_installation_id
    github_app_private_key_secret_id = var.github_app_private_key_secret_id
    rds_instance_identifier          = var.rds_instance_identifier
    db_password_secret_id            = var.db_password_secret_id
    db_binlog_retention_hours        = var.db_binlog_retention_hours
  })

  user_data_replace_on_change = true

  tags = {
    Name = "${var.name_prefix}-mgmt"
  }
}
