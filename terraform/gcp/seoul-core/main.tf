# -------------------------
# Locals
# -------------------------

locals {
  gcp_project_id                   = var.gcp_project_id
  mgmt_service_account_id          = var.mgmt_service_account_id
  name_prefix                      = "${var.project}-${var.region_alias}-gcp"
  mgmt_zone                        = "${var.gcp_region}-${var.zone_suffixes[0]}"
  mgmt_name                        = var.mgmt_instance_name != "" ? var.mgmt_instance_name : "${local.name_prefix}-mgmt"
  service_networking_prefix_length = tonumber(split("/", var.service_networking_cidr)[1])
  service_networking_address       = cidrhost(var.service_networking_cidr, 0)
}

# -------------------------
# Network
# -------------------------

module "net" {
  source = "../../modules/gcp/network"

  project_id  = local.gcp_project_id
  region      = var.gcp_region
  name_prefix = local.name_prefix

  cloud_index   = var.cloud_index
  region_index  = var.region_index
  zone_suffixes = var.zone_suffixes

  router_asn                   = var.gcp_router_asn
  enable_private_google_access = var.enable_private_google_access
  router_advertise_mode        = "CUSTOM"
  router_advertised_groups     = ["ALL_SUBNETS"]
  router_advertised_ip_ranges  = [var.service_networking_cidr]

  app_secondary_ranges = {
    (var.zone_suffixes[0]) = [
      {
        range_name    = local.gke_pods_range
        ip_cidr_range = local.gke_pods_cidr
      },
      {
        range_name    = local.gke_services_range
        ip_cidr_range = local.gke_services_cidr
      },
    ]
  }
}

# -------------------------
# Private Service Access (Service Networking)
# -------------------------

resource "google_project_service" "service_networking" {
  project = local.gcp_project_id
  service = "servicenetworking.googleapis.com"
}

resource "google_compute_global_address" "service_networking_range" {
  name          = "${local.name_prefix}-${var.service_networking_range_name}"
  project       = local.gcp_project_id
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = local.service_networking_address
  prefix_length = local.service_networking_prefix_length
  network       = module.net.network_self_link
}

resource "google_service_networking_connection" "private_services" {
  network                 = module.net.network_self_link
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.service_networking_range.name]

  depends_on = [google_project_service.service_networking]
}

# -------------------------
# Management VM
# -------------------------

module "mgmt" {
  source = "../../modules/gcp/compute-mgmt"

  project_id           = local.gcp_project_id
  region               = var.gcp_region
  zone                 = local.mgmt_zone
  name                 = local.mgmt_name
  machine_type         = var.mgmt_machine_type
  gke_cluster_name     = module.gke.name
  network_self_link    = module.net.network_self_link
  subnetwork_self_link = module.net.public_subnets[var.zone_suffixes[0]].self_link
  ssh_allowed_cidrs    = var.mgmt_allowed_ssh_cidrs

  service_account_id    = local.mgmt_service_account_id
  service_account_roles = var.mgmt_service_account_roles
  boot_disk_size_gb     = var.mgmt_boot_disk_size_gb

  github_repo                      = var.github_repo
  github_runner_label              = var.github_runner_label
  github_runner_version            = var.github_runner_version
  github_runner_scope              = var.github_runner_scope
  github_org                       = var.github_org
  github_runner_name               = var.github_runner_name
  github_app_id                    = var.github_app_id
  github_app_installation_id       = var.github_app_installation_id
  github_app_private_key_secret_id = var.github_app_private_key_secret_id
}
