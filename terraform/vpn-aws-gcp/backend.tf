terraform {
  backend "gcs" {
    bucket = "petcl-tfstate"
    prefix = "gcp/seoul/vpn"
  }
}
