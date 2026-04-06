locals {
  external_secrets_gsa_email = trimspace(var.gke_workload_sa_email) != "" ? trimspace(var.gke_workload_sa_email) : "external-secrets@${var.gcp_project_id}.iam.gserviceaccount.com"
  external_secrets_enabled   = local.external_secrets_gsa_email != ""
  external_secrets_sa_account_id = local.external_secrets_enabled ? (
    split("@", local.external_secrets_gsa_email)[0]
  ) : ""
}

resource "google_service_account" "external_secrets" {
  count        = local.external_secrets_enabled ? 1 : 0
  account_id   = local.external_secrets_sa_account_id
  display_name = "External Secrets Workload Identity"
}

resource "google_service_account_iam_member" "external_secrets_workload_identity" {
  count              = local.external_secrets_enabled ? 1 : 0
  service_account_id = google_service_account.external_secrets[0].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.gcp_project_id}.svc.id.goog[${var.external_secrets_namespace}/${var.external_secrets_service_account}]"
}

resource "google_project_iam_member" "external_secrets_secretmanager_access" {
  count   = local.external_secrets_enabled ? 1 : 0
  project = var.gcp_project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.external_secrets[0].email}"
}
