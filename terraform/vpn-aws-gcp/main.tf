provider "aws" {
  region = var.aws_region
}

provider "google" {}

data "terraform_remote_state" "aws_core" {
  backend = "s3"
  config = {
    bucket = var.aws_core_state_bucket
    key    = var.aws_core_state_key
    region = var.aws_region
  }
}

data "terraform_remote_state" "gcp_core" {
  backend = "gcs"
  config = {
    bucket = var.gcp_core_state_bucket
    prefix = var.gcp_core_state_prefix
  }
}

locals {
  aws_vpc_id = data.terraform_remote_state.aws_core.outputs.vpc_id

  aws_route_table_ids = length(var.aws_route_table_ids) > 0 ? var.aws_route_table_ids : distinct(concat(
    data.terraform_remote_state.aws_core.outputs.private_route_table_ids,
    data.terraform_remote_state.aws_core.outputs.database_route_table_ids
  ))

  gcp_project_id        = data.terraform_remote_state.gcp_core.outputs.project_id
  gcp_region            = data.terraform_remote_state.gcp_core.outputs.region
  gcp_network_name      = data.terraform_remote_state.gcp_core.outputs.network_name
  gcp_network_self_link = data.terraform_remote_state.gcp_core.outputs.network_self_link
  gcp_router_name       = data.terraform_remote_state.gcp_core.outputs.router.name
  gcp_router_asn        = data.terraform_remote_state.gcp_core.outputs.router.asn
  gcp_bgp_asn           = var.gcp_bgp_asn != null ? var.gcp_bgp_asn : local.gcp_router_asn
}

data "google_compute_router" "core" {
  name    = local.gcp_router_name
  project = local.gcp_project_id
  region  = local.gcp_region
  network = local.gcp_network_self_link
}

resource "google_compute_ha_vpn_gateway" "gcp_ha_gateway" {
  name    = "${var.vpn_name_prefix}-gcp-ha"
  project = local.gcp_project_id
  region  = local.gcp_region
  network = local.gcp_network_self_link
}

resource "aws_vpn_gateway" "aws_vgw" {
  vpc_id          = local.aws_vpc_id
  amazon_side_asn = var.aws_bgp_asn

  tags = {
    Name = "${var.vpn_name_prefix}-aws-vgw"
  }
}

resource "aws_customer_gateway" "gcp_cgw" {
  bgp_asn    = local.gcp_bgp_asn
  ip_address = google_compute_ha_vpn_gateway.gcp_ha_gateway.vpn_interfaces[0].ip_address
  type       = "ipsec.1"

  tags = {
    Name = "${var.vpn_name_prefix}-gcp-cgw"
  }
}

resource "aws_vpn_connection" "aws_to_gcp" {
  vpn_gateway_id      = aws_vpn_gateway.aws_vgw.id
  customer_gateway_id = aws_customer_gateway.gcp_cgw.id
  type                = "ipsec.1"
  static_routes_only  = false

  tags = {
    Name = "${var.vpn_name_prefix}-aws-to-gcp"
  }
}

resource "aws_vpn_gateway_route_propagation" "aws_routes" {
  for_each = toset(local.aws_route_table_ids)

  vpn_gateway_id = aws_vpn_gateway.aws_vgw.id
  route_table_id = each.value
}

resource "google_compute_external_vpn_gateway" "aws_peer" {
  name            = "${var.vpn_name_prefix}-aws-peer"
  project         = local.gcp_project_id
  redundancy_type = "SINGLE_IP_INTERNALLY_REDUNDANT"

  interface {
    id         = 0
    ip_address = aws_vpn_connection.aws_to_gcp.tunnel1_address
  }
}

resource "google_compute_vpn_tunnel" "gcp_tunnel_1" {
  name                            = "${var.vpn_name_prefix}-gcp-aws-tunnel-1"
  project                         = local.gcp_project_id
  region                          = local.gcp_region
  vpn_gateway                     = google_compute_ha_vpn_gateway.gcp_ha_gateway.id
  vpn_gateway_interface           = 0
  peer_external_gateway           = google_compute_external_vpn_gateway.aws_peer.id
  peer_external_gateway_interface = 0
  router                          = data.google_compute_router.core.self_link
  shared_secret                   = aws_vpn_connection.aws_to_gcp.tunnel1_preshared_key
  ike_version                     = 2
}

resource "google_compute_router_interface" "aws_tunnel_1" {
  name       = "${var.vpn_name_prefix}-if-1"
  project    = local.gcp_project_id
  region     = local.gcp_region
  router     = data.google_compute_router.core.name
  ip_range   = "${aws_vpn_connection.aws_to_gcp.tunnel1_cgw_inside_address}/30"
  vpn_tunnel = google_compute_vpn_tunnel.gcp_tunnel_1.name
}

resource "google_compute_router_peer" "aws_peer" {
  name            = "${var.vpn_name_prefix}-peer-1"
  project         = local.gcp_project_id
  region          = local.gcp_region
  router          = data.google_compute_router.core.name
  interface       = google_compute_router_interface.aws_tunnel_1.name
  peer_ip_address = aws_vpn_connection.aws_to_gcp.tunnel1_vgw_inside_address
  peer_asn        = var.aws_bgp_asn
  advertise_mode  = "CUSTOM"
  advertised_groups = [
    "ALL_SUBNETS",
  ]
}
