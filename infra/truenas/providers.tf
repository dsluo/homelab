terraform {
  required_providers {
    truenas = {
      source  = "truenas/truenas"
      version = "1.12.0"
    }
  }
}

provider "truenas" {
  insecure = var.insecure
}
