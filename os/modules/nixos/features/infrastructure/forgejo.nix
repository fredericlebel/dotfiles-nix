{
  config,
  lib,
  myLib,
  myMeta,
  pkgs,
  ...
}:

let
  cfg = config.my.features.infrastructure.forgejo;
  internalDomain = "${cfg.subdomain}.${myMeta.connectivity.tailnet}";
in
{
  options.my.features.infrastructure.forgejo = {
    enable = lib.mkEnableOption "Enable Forgejo (Containerized with Caddy/Tailscale and PostgreSQL)";

    subdomain = lib.mkOption {
      type = lib.types.str;
      default = "git";
      description = "Le sous-domaine utilisé pour l'identité réseau (Tailscale).";
    };

    sshPort = lib.mkOption {
      type = lib.types.port;
      default = 2222;
      description = "Port SSH utilisé par le serveur intégré de Forgejo.";
    };

    envFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers un fichier d'environnement (ex: géré par SOPS) pour les secrets (FORGEJO__database__PASSWD, FORGEJO_OIDC_CLIENT_ID, FORGEJO_OIDC_CLIENT_SECRET).";
    };

    dbPasswordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers le fichier contenant le mot de passe de la base de données PostgreSQL (pour l'initialisation).";
    };

    oidc = {
      enable = lib.mkEnableOption "Authentification OIDC (ex: Pocket ID) pour Forgejo";

      name = lib.mkOption {
        type = lib.types.str;
        default = "PocketID";
        description = "Nom de la source d'authentification OAuth2 dans Forgejo (détermine /user/oauth2/<name>/callback).";
      };

      autoDiscoverUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://id.${myMeta.connectivity.rootDomain}/.well-known/openid-configuration";
        description = "URL de découverte OpenID Connect (.well-known/openid-configuration).";
      };

      scopes = lib.mkOption {
        type = lib.types.str;
        default = "openid email profile groups";
        description = "Scopes OIDC demandés au fournisseur d'identité.";
      };

      accountLinking = lib.mkOption {
        type = lib.types.enum [
          "disabled"
          "login"
          "auto"
        ];
        default = "login";
        description = "Stratégie de liaison d'un compte OIDC avec un compte Forgejo existant.";
      };

      enableAutoRegistration = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Créer automatiquement un compte Forgejo lors de la première connexion OIDC.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    my.features.infrastructure.caddy.enable = true;
    my.features.infrastructure.postgresql.databases = [ "forgejo" ];
    my.features.infrastructure.postgresql.userPasswordFiles = lib.mkIf (cfg.dbPasswordFile != null) {
      forgejo = cfg.dbPasswordFile;
    };

    services.caddy.virtualHosts."${internalDomain}" = {
      logFormat = myLib.caddy.mkAccessLogFormat internalDomain;
      extraConfig = myLib.caddy.mkTailscaleHost {
        inherit (cfg) subdomain;
        port = 3000;
        maxBodySize = "512MB";
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/forgejo 0755 1000 1000 -"
    ];

    networking.firewall.allowedTCPPorts = [ cfg.sshPort ];

    virtualisation.oci-containers = {
      backend = "podman";
      containers.forgejo = {
        # renovate: datasource=docker depName=codeberg.org/forgejo/forgejo
        image = "codeberg.org/forgejo/forgejo:17";
        ports = [
          "127.0.0.1:3000:3000"
          "${toString cfg.sshPort}:22"
        ];
        environment = {
          USER_UID = "1000";
          USER_GID = "1000";
          FORGEJO__database__DB_TYPE = "postgres";
          FORGEJO__database__HOST = "${config.networking.hostName}.${myMeta.connectivity.tailnet}:5432";
          FORGEJO__database__NAME = "forgejo";
          FORGEJO__database__USER = "forgejo";
          FORGEJO__server__ROOT_URL = "https://${internalDomain}/";
          FORGEJO__server__SSH_PORT = toString cfg.sshPort;
          FORGEJO__server__SSH_DOMAIN = "${config.networking.hostName}.${myMeta.connectivity.tailnet}";
        }
        // lib.optionalAttrs cfg.oidc.enable {
          FORGEJO__oauth2_client__ACCOUNT_LINKING = cfg.oidc.accountLinking;
          FORGEJO__oauth2_client__ENABLE_AUTO_REGISTRATION = lib.boolToString cfg.oidc.enableAutoRegistration;
          FORGEJO__oauth2_client__USERNAME = "nickname";
          FORGEJO__oauth2_client__UPDATE_AVATAR = "true";
        };
        environmentFiles = lib.mkIf (cfg.envFile != null) [ cfg.envFile ];
        volumes = [
          "/var/lib/forgejo:/data"
          "/etc/localtime:/etc/localtime:ro"
        ];
      };
    };

    systemd.services.forgejo-oidc-setup = lib.mkIf (cfg.oidc.enable && cfg.envFile != null) {
      description = "Configuration déclarative de la source OIDC Forgejo via SOPS";
      after = [
        "podman-forgejo.service"
        "sops-install-secrets.service"
        "postgresql.service"
        "caddy.service"
      ]
      ++ lib.optional config.services.pocket-id.enable "pocket-id.service";
      wants = [
        "podman-forgejo.service"
        "sops-install-secrets.service"
        "caddy.service"
      ]
      ++ lib.optional config.services.pocket-id.enable "pocket-id.service";
      wantedBy = [ "multi-user.target" ];
      path = [
        pkgs.coreutils
        pkgs.curl
        pkgs.gawk
        pkgs.gnugrep
        pkgs.podman
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
      };
      script = ''
        set -euo pipefail

        if [ ! -f "${cfg.envFile}" ]; then
          echo "Fichier envFile introuvable (${cfg.envFile}), configuration OIDC ignorée."
          exit 0
        fi

        CLIENT_ID=$(grep -E '^FORGEJO_OIDC_CLIENT_ID=' "${cfg.envFile}" | cut -d= -f2- | tr -d '"' | tr -d "'" || true)
        CLIENT_SECRET=$(grep -E '^FORGEJO_OIDC_CLIENT_SECRET=' "${cfg.envFile}" | cut -d= -f2- | tr -d '"' | tr -d "'" || true)

        if [ -z "$CLIENT_ID" ] || [ -z "$CLIENT_SECRET" ]; then
          echo "FORGEJO_OIDC_CLIENT_ID ou FORGEJO_OIDC_CLIENT_SECRET absent dans ${cfg.envFile}, configuration OIDC en attente."
          exit 0
        fi

        for _ in $(seq 1 30); do
          if podman exec -u 1000 forgejo forgejo admin auth list >/dev/null 2>&1; then
            break
          fi
          sleep 2
        done

        for _ in $(seq 1 30); do
          if curl -fsS --max-time 5 "${cfg.oidc.autoDiscoverUrl}" >/dev/null 2>&1; then
            break
          fi
          sleep 2
        done

        AUTH_ID=$(podman exec -u 1000 forgejo forgejo admin auth list | awk -v name="${cfg.oidc.name}" '$1 ~ /^[0-9]+$/ && $2 == name { print $1; exit }' || true)

        if [ -n "$AUTH_ID" ]; then
          echo "Mise à jour de la source OIDC Forgejo '${cfg.oidc.name}' (ID=$AUTH_ID)..."
          podman exec -u 1000 forgejo forgejo admin auth update-oauth \
            --id "$AUTH_ID" \
            --name "${cfg.oidc.name}" \
            --provider openidConnect \
            --key "$CLIENT_ID" \
            --secret "$CLIENT_SECRET" \
            --auto-discover-url "${cfg.oidc.autoDiscoverUrl}" \
            --scopes "${cfg.oidc.scopes}"
        else
          echo "Création de la source OIDC Forgejo '${cfg.oidc.name}'..."
          podman exec -u 1000 forgejo forgejo admin auth add-oauth \
            --name "${cfg.oidc.name}" \
            --provider openidConnect \
            --key "$CLIENT_ID" \
            --secret "$CLIENT_SECRET" \
            --auto-discover-url "${cfg.oidc.autoDiscoverUrl}" \
            --scopes "${cfg.oidc.scopes}"
        fi
      '';
    };
  };
}
