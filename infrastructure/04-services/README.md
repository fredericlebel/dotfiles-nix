# 🚀 04-services (Services Applicatifs & Identités)

Ce niveau gère la configuration déclarative des services applicatifs de haut niveau via leurs API, à commencer par les clients OIDC de **Pocket ID** (`https://id.opval.com`).

## Ressources gérées

- **Pocket ID** (`pocket-id/pocketid` `~> 3.0`, compatible Pocket ID v3) :
    - Client OIDC `Forgejo` (`https://git.taila562f9.ts.net/user/oauth2/PocketID/callback`)

> [!NOTE]
> Lorsque `restrictAdminToPrivateNetworks = true` sur Pocket ID, `/api/admin/*` n'est accessible que depuis loopback et le Tailnet (`100.64.0.0/10`). Utilisez `ecaz` comme Exit Node Tailscale ou un override DNS `id.opval.com → 100.87.11.46` lors de l'exécution de `just tofu-plan` / `just tofu-apply 04-services`.

## Prérequis & Utilisation

1. Déployer `ecaz` avec `pocket-id-api-key` configuré (`just deploy ecaz`).
2. Initialiser et appliquer ce layer (la clé API `POCKETID_API_TOKEN` est injectée automatiquement depuis `os/secrets/ecaz.yaml` via SOPS) :
    ```bash
    just tofu-init 04-services
    just tofu-plan 04-services
    just tofu-apply 04-services
    ```
3. Récupérer le `client_id` et le `client_secret` générés pour Forgejo :
    ```bash
    just with-secrets tofu -chdir=infrastructure/04-services output forgejo_client_id
    just with-secrets tofu -chdir=infrastructure/04-services output -raw forgejo_client_secret
    ```
4. Reporter `FORGEJO_OIDC_CLIENT_ID` et `FORGEJO_OIDC_CLIENT_SECRET` dans `forgejo-env` (`just edit-secret ecaz`) puis déployer `ecaz` (`just deploy ecaz`).

## Dépendances

- Nécessite les niveaux `01-core-network/` et `02-compute/` (et l'instance Pocket ID active sur `ecaz`).
