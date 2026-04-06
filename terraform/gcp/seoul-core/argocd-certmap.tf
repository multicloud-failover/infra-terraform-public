locals {
  argocd_cert_manager_map_name = trimspace(var.argocd_cert_manager_map_name) != "" ? trimspace(var.argocd_cert_manager_map_name) : "${local.name_prefix}-argocd-map"
  argocd_root_domain           = trimspace(var.argocd_root_domain)
  argocd_wildcard_domain       = "*.${local.argocd_root_domain}"
  argocd_root_entry_name       = "${local.name_prefix}-argocd-root"
  argocd_wildcard_entry_name   = "${local.name_prefix}-argocd-wildcard"
}

resource "google_certificate_manager_certificate_map" "argocd" {
  provider = google-beta
  name     = local.argocd_cert_manager_map_name
  project  = local.gcp_project_id
}

locals {
  argocd_cert_manager_certificate_id = var.argocd_cert_manager_certificate_id != "" ? var.argocd_cert_manager_certificate_id : "projects/${local.gcp_project_id}/locations/global/certificates/petclinic"
}

resource "google_certificate_manager_certificate_map_entry" "argocd_root" {
  provider     = google-beta
  name         = local.argocd_root_entry_name
  project      = local.gcp_project_id
  map          = google_certificate_manager_certificate_map.argocd.name
  certificates = [local.argocd_cert_manager_certificate_id]
  hostname     = local.argocd_root_domain
}

resource "google_certificate_manager_certificate_map_entry" "argocd_wildcard" {
  provider     = google-beta
  name         = local.argocd_wildcard_entry_name
  project      = local.gcp_project_id
  map          = google_certificate_manager_certificate_map.argocd.name
  certificates = [local.argocd_cert_manager_certificate_id]
  hostname     = local.argocd_wildcard_domain
}
