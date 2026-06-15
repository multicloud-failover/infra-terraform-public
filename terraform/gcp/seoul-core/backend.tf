terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 7.36"
    }
  }

  backend "gcs" {
    bucket = "petcl-tfstate"
    prefix = "gcp/seoul"
  }
}
