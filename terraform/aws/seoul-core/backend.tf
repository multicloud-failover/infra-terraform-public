terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.2"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12"
    }
  }

  backend "s3" {
    bucket       = "petcl-tfstate"
    key          = "aws/seoul/core/terraform.tfstate"
    region       = "ap-northeast-2"
    use_lockfile = true
    encrypt      = true
  }
}
