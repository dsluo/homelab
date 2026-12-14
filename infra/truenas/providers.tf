terraform {
  required_providers {
    truenas = {
      source  = "truenas/truenas"
      version = "1.10.0"
    }
  }
}

provider "truenas" {
  insecure = var.insecure
}
