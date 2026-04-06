# -------------------------
# Locals
# -------------------------

locals {
  # Reuse CIDR derivation for GKE-specific ranges
  gke_cr_octet       = var.cloud_index * 10 + var.region_index
  gke_pods_cidr      = format("10.%d.224.0/21", local.gke_cr_octet)
  gke_services_cidr  = format("10.%d.240.0/24", local.gke_cr_octet)
  gke_master_cidr    = format("10.%d.250.0/28", local.gke_cr_octet)
  gke_pods_range     = "${local.name_prefix}-gke-pods"
  gke_services_range = "${local.name_prefix}-gke-svcs"
  gke_name           = "${local.name_prefix}-gke"
  gke_zones          = [for suf in var.zone_suffixes : "${var.gcp_region}-${suf}"]
}

data "google_project" "current" {
  project_id = var.gcp_project_id
}

locals {
  gke_node_sa_email = "${data.google_project.current.number}-compute@developer.gserviceaccount.com"
}

# -------------------------
# GKE
# -------------------------

module "gke" {
  source  = "terraform-google-modules/kubernetes-engine/google//modules/private-cluster"
  version = "~> 34.0"

  project_id         = var.gcp_project_id
  name               = local.gke_name
  region             = var.gcp_region
  regional           = true
  zones              = local.gke_zones
  identity_namespace = "${var.gcp_project_id}.svc.id.goog"

  gateway_api_channel = var.gke_gateway_api_channel

  service_account        = local.gke_node_sa_email
  create_service_account = false

  network    = module.net.network_name
  subnetwork = module.net.app_subnets[var.zone_suffixes[0]].name

  ip_range_pods     = local.gke_pods_range
  ip_range_services = local.gke_services_range

  enable_private_nodes    = true
  enable_private_endpoint = true
  master_ipv4_cidr_block  = local.gke_master_cidr
  deletion_protection     = false

  master_authorized_networks = [
    {
      cidr_block   = module.net.public_subnets[var.zone_suffixes[0]].cidr
      display_name = "mgmt-subnet"
    }
  ]

  http_load_balancing        = true
  network_policy             = false
  horizontal_pod_autoscaling = false
  filestore_csi_driver       = false
  dns_cache                  = false

  remove_default_node_pool = true

  node_pools = [
    {
      name         = "default-pool"
      machine_type = var.gke_node_machine_type
      min_count    = var.gke_min_node_count
      max_count    = var.gke_max_node_count
      disk_size_gb = var.gke_node_disk_size_gb
      disk_type    = "pd-balanced"
      image_type   = "COS_CONTAINERD"
      auto_repair  = true
      auto_upgrade = true
      spot         = false
    }
  ]

  node_pools_oauth_scopes = {
    all = [
      "https://www.googleapis.com/auth/cloud-platform",
    ]
  }
}

resource "google_project_iam_member" "gke_nodes_artifact_registry_reader" {
  project = var.gcp_project_id
  role    = "roles/artifactregistry.reader"
  member  = "serviceAccount:${local.gke_node_sa_email}"
}
