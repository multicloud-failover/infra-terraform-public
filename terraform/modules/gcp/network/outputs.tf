output "network_name" {
  value = google_compute_network.main.name
}

output "network_self_link" {
  value = google_compute_network.main.self_link
}

output "vpc_cidr" {
  value = local.vpc_cidr
}

output "public_subnets" {
  value = {
    for k, subnet in google_compute_subnetwork.public :
    k => {
      name      = subnet.name
      cidr      = subnet.ip_cidr_range
      self_link = subnet.self_link
    }
  }
}

output "app_subnets" {
  value = {
    for k, subnet in google_compute_subnetwork.app :
    k => {
      name      = subnet.name
      cidr      = subnet.ip_cidr_range
      self_link = subnet.self_link
    }
  }
}

output "db_subnets" {
  value = {
    for k, subnet in google_compute_subnetwork.db :
    k => {
      name      = subnet.name
      cidr      = subnet.ip_cidr_range
      self_link = subnet.self_link
    }
  }
}

output "router" {
  value = {
    name = google_compute_router.main.name
    asn  = var.router_asn
  }
}

output "nat" {
  value = {
    name   = google_compute_router_nat.egress.name
    region = var.region
  }
}
