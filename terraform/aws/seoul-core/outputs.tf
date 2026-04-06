# -------------------------
# Network
# -------------------------
output "vpc_id" {
  value = module.net.vpc_id
}

output "public_subnet_ids" {
  value = module.net.public_subnet_ids
}

output "private_app_subnet_ids" {
  value = module.net.private_app_subnet_ids
}

output "private_db_subnet_ids" {
  value = module.net.private_db_subnet_ids
}

output "public_route_table_ids" {
  value = module.net.public_route_table_ids
}

output "private_route_table_ids" {
  value = module.net.private_route_table_ids
}

output "database_route_table_ids" {
  value = module.net.database_route_table_ids
}

# -------------------------
# EKS
# -------------------------

output "eks_cluster_name" {
  value = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "aws_load_balancer_controller_role_arn" {
  value = module.eks.aws_load_balancer_controller_role_arn
}

output "aws_load_balancer_controller_role_name" {
  description = "IRSA role name used by the aws-load-balancer-controller service account"
  value       = regex("[^/]+$", module.eks.aws_load_balancer_controller_role_arn)
}

output "eks_oidc_provider_arn" {
  description = "OIDC provider ARN for IRSA"
  value       = module.eks.oidc_provider_arn
}

output "eks_oidc_issuer_url" {
  description = "OIDC issuer URL for the EKS cluster"
  value       = module.eks.cluster_oidc_issuer_url
}

# -------------------------
# RDS
# -------------------------

output "rds_endpoint" {
  value = module.rds.db_endpoint
}

/*
output "rds_security_group_id" {
  value = module.rds.db_sg_id
}
*/

# -------------------------
# EC2
# -------------------------

output "ec2_public_ip" {
  value = module.ec2.public_ip
}

output "ec2_instance_id" {
  value = module.ec2.instance_id
}

output "ec2_security_group_id" {
  value = module.ec2.security_group_id
}

# -------------------------
# Karpenter
# -------------------------

output "karpenter_irsa_role_arn" {
  description = "IAM role ARN used by the Karpenter controller service account"
  value       = module.karpenter.iam_role_arn
}

output "karpenter_irsa_role_name" {
  description = "IAM role name used by the Karpenter controller service account"
  value       = regex("[^/]+$", module.karpenter.iam_role_arn)
}

output "karpenter_node_role_name" {
  description = "IAM role name assigned to nodes launched by Karpenter"
  value       = module.karpenter.node_iam_role_name
}

output "karpenter_queue_name" {
  description = "SQS queue name used by Karpenter for interruption handling"
  value       = module.karpenter.queue_name
}

# -------------------------
# External Secrets
# -------------------------

output "external_secrets_role_arn" {
  description = "IRSA role ARN for External Secrets Operator."
  value       = aws_iam_role.external_secrets.arn
}

output "external_secrets_role_name" {
  description = "IRSA role name for External Secrets Operator."
  value       = aws_iam_role.external_secrets.name
}

output "external_secrets_policy_arn" {
  description = "IAM policy ARN attached to External Secrets Operator."
  value       = aws_iam_policy.external_secrets.arn
}

output "external_secrets_policy_name" {
  description = "IAM policy name attached to External Secrets Operator."
  value       = aws_iam_policy.external_secrets.name
}

# -------------------------
# ExternalDNS
# -------------------------

output "external_dns_role_arn" {
  description = "IRSA role ARN for ExternalDNS."
  value       = aws_iam_role.external_dns.arn
}

output "external_dns_role_name" {
  description = "IRSA role name for ExternalDNS."
  value       = aws_iam_role.external_dns.name
}

output "external_dns_policy_arn" {
  description = "IAM policy ARN attached to ExternalDNS."
  value       = aws_iam_policy.external_dns.arn
}

output "external_dns_policy_name" {
  description = "IAM policy name attached to ExternalDNS."
  value       = aws_iam_policy.external_dns.name
}
