data "google_compute_image" "ubuntu" {
  count       = var.ubuntu_image_self_link == "" ? 1 : 0
  family      = var.ubuntu_image_family
  project     = var.ubuntu_image_project
  most_recent = true
}

resource "google_service_account" "mgmt" {
  account_id   = var.service_account_id
  display_name = "petcl mgmt service account"
  project      = var.project_id
}

resource "google_project_iam_member" "mgmt_sa_roles" {
  for_each = toset(var.service_account_roles)

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.mgmt.email}"
}

resource "google_compute_firewall" "ssh" {
  name    = "${var.name}-ssh"
  project = var.project_id
  network = var.network_self_link

  direction     = "INGRESS"
  priority      = 1000
  source_ranges = var.ssh_allowed_cidrs
  target_tags   = [var.name]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  description = "Allow SSH to ${var.name}"
}

resource "google_compute_instance" "mgmt" {
  name         = var.name
  project      = var.project_id
  machine_type = var.machine_type
  zone         = var.zone

  tags = [var.name]

  boot_disk {
    initialize_params {
      image = var.ubuntu_image_self_link != "" ? var.ubuntu_image_self_link : data.google_compute_image.ubuntu[0].self_link
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = var.subnetwork_self_link

    access_config {
      // Ephemeral public IP for management access
    }
  }

  metadata = {
    startup-script = templatefile("${path.module}/startup_mgmt.sh", {
      project_id                    = var.project_id
      region                        = var.region
      instance_name                 = var.name
      gke_cluster_name              = var.gke_cluster_name
      kubeconfig_users              = var.kubeconfig_users
      github_repo                   = var.github_repo
      github_runner_label           = var.github_runner_label
      github_runner_version         = var.github_runner_version
      github_runner_scope           = var.github_runner_scope
      github_org                    = var.github_org
      github_runner_name            = var.github_runner_name
      github_app_id                 = var.github_app_id
      github_app_installation_id    = var.github_app_installation_id
      github_app_private_key_secret = var.github_app_private_key_secret_id
    })
  }

  service_account {
    email  = google_service_account.mgmt.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  labels = {
    managed_by = "terraform"
    role       = "mgmt"
  }
}
