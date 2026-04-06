locals {
  # 10.CR.0.0/16 (C=cloud_index, R=region_index)
  cr_octet = var.cloud_index * 10 + var.region_index
  vpc_cidr = format("10.%d.0.0/16", local.cr_octet)

  # ex) {"a"=1, "b"=2}
  zone_index_map = {
    for idx, suf in var.zone_suffixes :
    suf => idx + 1
  }

  tier_index = {
    public = 1
    app    = 2
    db     = 3
  }

  public_subnets = {
    for suf in var.zone_suffixes :
    suf => {
      name = "${var.name_prefix}-sb-pub-${local.zone_index_map[suf]}"
      cidr = format(
        "10.%d.%d.0/24",
        local.cr_octet,
        local.zone_index_map[suf] * 10 + local.tier_index.public
      )
    }
  }

  app_subnets = {
    for suf in var.zone_suffixes :
    suf => {
      name = "${var.name_prefix}-sb-app-${local.zone_index_map[suf]}"
      cidr = format(
        "10.%d.%d.0/24",
        local.cr_octet,
        local.zone_index_map[suf] * 10 + local.tier_index.app
      )
    }
  }

  db_subnets = {
    for suf in var.zone_suffixes :
    suf => {
      name = "${var.name_prefix}-sb-db-${local.zone_index_map[suf]}"
      cidr = format(
        "10.%d.%d.0/24",
        local.cr_octet,
        local.zone_index_map[suf] * 10 + local.tier_index.db
      )
    }
  }
}

resource "google_compute_network" "main" {
  name                    = "${var.name_prefix}-vpc"
  project                 = var.project_id
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

resource "google_compute_subnetwork" "public" {
  for_each = local.public_subnets

  project                  = var.project_id
  name                     = each.value.name
  ip_cidr_range            = each.value.cidr
  region                   = var.region
  network                  = google_compute_network.main.id
  stack_type               = "IPV4_ONLY"
  private_ip_google_access = false
}

resource "google_compute_subnetwork" "app" {
  for_each = local.app_subnets

  project                  = var.project_id
  name                     = each.value.name
  ip_cidr_range            = each.value.cidr
  region                   = var.region
  network                  = google_compute_network.main.id
  stack_type               = "IPV4_ONLY"
  private_ip_google_access = var.enable_private_google_access

  dynamic "secondary_ip_range" {
    for_each = lookup(var.app_secondary_ranges, each.key, [])
    content {
      range_name    = secondary_ip_range.value.range_name
      ip_cidr_range = secondary_ip_range.value.ip_cidr_range
    }
  }
}

resource "google_compute_subnetwork" "db" {
  for_each = local.db_subnets

  project                  = var.project_id
  name                     = each.value.name
  ip_cidr_range            = each.value.cidr
  region                   = var.region
  network                  = google_compute_network.main.id
  stack_type               = "IPV4_ONLY"
  private_ip_google_access = var.enable_private_google_access
}

resource "google_compute_router" "main" {
  name    = "${var.name_prefix}-cr"
  project = var.project_id
  region  = var.region
  network = google_compute_network.main.id

  bgp {
    asn               = var.router_asn
    advertise_mode    = var.router_advertise_mode
    advertised_groups = var.router_advertised_groups
    dynamic "advertised_ip_ranges" {
      for_each = var.router_advertised_ip_ranges
      content {
        range = advertised_ip_ranges.value
      }
    }
  }
}

resource "google_compute_router_nat" "egress" {
  name    = "${var.name_prefix}-nat"
  project = var.project_id
  region  = var.region
  router  = google_compute_router.main.name

  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  # Apply NAT only to private tiers (app/db); public subnets keep direct egress.
  dynamic "subnetwork" {
    for_each = {
      for subnet in concat(
        values(google_compute_subnetwork.app),
        values(google_compute_subnetwork.db)
      ) : subnet.name => subnet
    }
    content {
      name                    = subnetwork.value.self_link
      source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
    }
  }
}

resource "google_compute_firewall" "allow_internal" {
  name    = "${var.name_prefix}-allow-internal"
  project = var.project_id
  network = google_compute_network.main.name

  direction     = "INGRESS"
  priority      = 65534
  source_ranges = [local.vpc_cidr]

  allow {
    protocol = "all"
  }

  description = "Allow intra-VPC traffic across all tiers."
}

resource "google_compute_firewall" "allow_egress" {
  name    = "${var.name_prefix}-allow-egress"
  project = var.project_id
  network = google_compute_network.main.name

  direction          = "EGRESS"
  priority           = 65534
  destination_ranges = ["0.0.0.0/0"]

  allow {
    protocol = "all"
  }

  description = "Allow egress; NAT will provide internet exit for private subnets."
}
