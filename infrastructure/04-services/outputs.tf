output "forgejo_client_id" {
  description = "Client ID OIDC Pocket ID pour Forgejo"
  value       = pocketid_client.forgejo.id
}

output "forgejo_client_secret" {
  description = "Client Secret OIDC Pocket ID pour Forgejo (à reporter dans os/secrets/ecaz.yaml -> forgejo-env)"
  value       = pocketid_client.forgejo.client_secret
  sensitive   = true
}
