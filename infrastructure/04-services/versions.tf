terraform {
  required_version = ">= 1.6.0"

  required_providers {
    pocketid = {
      source  = "pocket-id/pocketid"
      version = "~> 2.0"
    }
  }

  backend "pg" {
    schema_name = "layer_04_services"
  }
}
