output "instance_name" {
  value = google_compute_instance.mgmt.name
}

output "zone" {
  value = google_compute_instance.mgmt.zone
}

output "internal_ip" {
  value = google_compute_instance.mgmt.network_interface[0].network_ip
}

output "external_ip" {
  value = google_compute_instance.mgmt.network_interface[0].access_config[0].nat_ip
}

output "service_account_email" {
  value = google_service_account.mgmt.email
}
