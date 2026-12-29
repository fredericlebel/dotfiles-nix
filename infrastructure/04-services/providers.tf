# L'authentification au provider Pocket ID se fait via la variable d'environnement POCKETID_API_TOKEN
provider "pocketid" {
  base_url = var.pocketid_base_url
}
