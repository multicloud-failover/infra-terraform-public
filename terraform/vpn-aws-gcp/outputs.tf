output "aws_vpn_connection_id" {
  value = aws_vpn_connection.aws_to_gcp.id
}

output "aws_vpn_tunnel1_address" {
  value = aws_vpn_connection.aws_to_gcp.tunnel1_address
}

output "gcp_ha_vpn_gateway_ip" {
  value = google_compute_ha_vpn_gateway.gcp_ha_gateway.vpn_interfaces[0].ip_address
}

output "gcp_vpn_tunnel_1" {
  value = google_compute_vpn_tunnel.gcp_tunnel_1.name
}
