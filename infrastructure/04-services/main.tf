# Clients OIDC gérés de façon déclarative dans Pocket ID

resource "pocketid_client" "forgejo" {
  name = "Forgejo"
  callback_urls = [
    "https://git.${var.tailnet_domain}/user/oauth2/PocketID/callback",
  ]
  is_public    = false
  pkce_enabled = true
}
