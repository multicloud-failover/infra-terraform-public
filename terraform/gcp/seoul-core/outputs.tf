# -------------------------
# Network
# -------------------------
output "vpc_cidr" {
  value = module.net.vpc_cidr
}

output "network_name" {
  value = module.net.network_name
}

output "network_self_link" {
  value = module.net.network_self_link
}

output "public_subnets" {
  value = module.net.public_subnets
}

output "app_subnets" {
  value = module.net.app_subnets
}

output "db_subnets" {
  value = module.net.db_subnets
}

output "router" {
  value = module.net.router
}

output "nat" {
  value = module.net.nat
}

# -------------------------
# Management VM
# -------------------------
output "mgmt_instance" {
  value = {
    name                  = module.mgmt.instance_name
    zone                  = module.mgmt.zone
    internal_ip           = module.mgmt.internal_ip
    external_ip           = module.mgmt.external_ip
    service_account_email = module.mgmt.service_account_email
  }
}

# -------------------------
# Core
# -------------------------
output "project_id" {
  value = var.gcp_project_id
}

output "region" {
  value = var.gcp_region
}

output "cluster_name" {
  value = module.gke.name
}

output "gke_workload_sa_email" {
  value = local.external_secrets_gsa_email
}

output "argocd_security_policy_name" {
  value = local.argocd_security_policy_enabled ? google_compute_security_policy.argocd[0].name : null
}

# -------------------------
# GKE
# -------------------------
output "gke" {
  value = {
    name      = module.gke.name
    endpoint  = module.gke.endpoint
    ca_cert   = module.gke.ca_certificate
    node_pool = module.gke.node_pools_names
  }
  sensitive = true
}
