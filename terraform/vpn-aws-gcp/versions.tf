terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.2"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 7.38"
    }
  }
}
