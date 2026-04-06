output "cluster_name" {
  description = "EKS cluster name"
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS cluster API endpoint"
  value       = module.eks.cluster_endpoint
}

output "cluster_version" {
  description = "EKS cluster version"
  value       = module.eks.cluster_version
}

output "cluster_certificate_authority_data" {
  value = module.eks.cluster_certificate_authority_data
}

output "oidc_provider_arn" {
  description = "OIDC provider ARN for IRSA"
  value       = module.eks.oidc_provider_arn
}

output "cluster_oidc_issuer_url" {
  description = "OIDC issuer URL for the EKS cluster"
  value       = data.aws_eks_cluster.eks_cluster.identity[0].oidc[0].issuer
}

output "node_security_group_id" {
  description = "Node shared security group id"
  value       = module.eks.node_security_group_id
}

output "aws_load_balancer_controller_role_arn" {
  description = "IRSA role used by the aws-load-balancer-controller service account"
  value       = aws_iam_role.aws_lb_controller.arn
}
