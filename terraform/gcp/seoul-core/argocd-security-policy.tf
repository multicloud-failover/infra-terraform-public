locals {
  argocd_security_policy_enabled = length(var.argocd_allowed_cidrs) > 0
  argocd_security_policy_name    = trimspace(var.argocd_security_policy_name) != "" ? trimspace(var.argocd_security_policy_name) : "${local.name_prefix}-argocd-allowlist"
}

resource "google_compute_security_policy" "argocd" {
  count   = local.argocd_security_policy_enabled ? 1 : 0
  project = local.gcp_project_id
  name    = local.argocd_security_policy_name

  rule {
    action      = "allow"
    priority    = 1000
    description = "Allow trusted Argo CD admin IPs"

    match {
      versioned_expr = "SRC_IPS_V1"

      config {
        src_ip_ranges = var.argocd_allowed_cidrs
      }
    }
  }

  rule {
    action      = "deny(403)"
    priority    = 2147483647
    description = "Default deny for Argo CD admin surface"

    match {
      versioned_expr = "SRC_IPS_V1"

      config {
        src_ip_ranges = ["*"]
      }
    }
  }
}
