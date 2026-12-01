terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket = "kubequest-tls7-tfstate-mg"
    key    = "cluster.tfstate"
    region = "eu-north-1"
  }
}

provider "aws" {
  region = var.aws_region
}
