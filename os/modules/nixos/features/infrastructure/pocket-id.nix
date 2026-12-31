{
  config,
  lib,
  myLib,
  myMeta,
  ...
}:
let
  cfg = config.my.features.infrastructure.pocket-id;
  effectiveDomain =
    if cfg.domain != null then
      cfg.domain
    else if cfg.public then
      "${cfg.subdomain}.${myMeta.connectivity.rootDomain}"
    else
      "${cfg.subdomain}.${myMeta.connectivity.tailnet}";
in
{
  options.my.features.infrastructure.pocket-id = {
    enable = lib.mkEnableOption "Pocket ID (Fournisseur OIDC orienté Passkeys)";

    subdomain = lib.mkOption {
      type = lib.types.str;
      default = "id";
      description = "Sous-domaine utilisé pour Pocket ID.";
    };

    public = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Exposer Pocket ID publiquement sur `<subdomain>.<rootDomain>` (HTTPS Let's Encrypt) plutôt que uniquement sur le Tailnet.";
    };

    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Nom de domaine complet personnalisé (surcharge `<subdomain>.<rootDomain>` ou `<subdomain>.<tailnet>`).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 1411;
      description = "Port d'écoute local du service Pocket ID.";
    };

    usePostgres = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Utiliser PostgreSQL local (authentification peer via socket Unix) et stocker les uploads en base.";
    };

    encryptionKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers le secret SOPS contenant ENCRYPTION_KEY.";
    };

    staticApiKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin optionnel vers un secret SOPS contenant STATIC_API_KEY (pour le provisioning OpenTofu/API).";
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin optionnel vers un fichier d'environnement SOPS pour des secrets additionnels (ex: SMTP, MaxMind).";
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.oneOf [
          lib.types.str
          lib.types.int
          lib.types.bool
        ]
      );
      default = { };
      description = "Variables d'environnement additionnelles transmises à services.pocket-id.settings.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.encryptionKeyFile != null;
        message = "my.features.infrastructure.pocket-id.encryptionKeyFile doit être défini (ex: via un secret SOPS).";
      }
    ];

    my.features.infrastructure.caddy = {
      enable = true;
      openPublicPorts = lib.mkIf cfg.public true;
    };

    my.features.infrastructure.postgresql = lib.mkIf cfg.usePostgres {
      enable = true;
      databases = [ config.services.pocket-id.user ];
    };

    services.caddy.virtualHosts."${effectiveDomain}" =
      let
        webauthnPermissions = "camera=(), microphone=(), geolocation=(), payment=(), usb=(), publickey-credentials-get=(self), publickey-credentials-create=(self)";
        pocketIdProxyConfig = ''
          transport http {
            dial_timeout 30s
            response_header_timeout 60s
          }
        '';
      in
      {
        logFormat = myLib.caddy.mkAccessLogFormat effectiveDomain;
        extraConfig =
          if cfg.public then
            myLib.caddy.mkPublicHost {
              inherit (cfg) port;
              maxBodySize = "5MB";
              frameOptions = "DENY";
              permissionsPolicy = webauthnPermissions;
              tlsProtocols = "tls1.3";
              rateLimitZones = [
                {
                  name = "pocket_id_global";
                  events = 120;
                  window = "1m";
                }
                {
                  name = "pocket_id_auth_burst";
                  paths = [
                    "/api/webauthn/*"
                    "/api/oidc/*"
                    "/api/one-time-access-token*"
                  ];
                  events = 8;
                  window = "10s";
                }
                {
                  name = "pocket_id_auth_sustained";
                  paths = [
                    "/api/webauthn/*"
                    "/api/oidc/*"
                    "/api/one-time-access-token*"
                  ];
                  events = 20;
                  window = "1m";
                }
              ];
              reverseProxyExtraConfig = pocketIdProxyConfig;
            }
          else
            myLib.caddy.mkTailscaleHost {
              inherit (cfg) subdomain port;
              maxBodySize = "5MB";
              frameOptions = "DENY";
              permissionsPolicy = webauthnPermissions;
              reverseProxyExtraConfig = pocketIdProxyConfig;
            };
      };

    services.pocket-id = {
      enable = true;
      credentials = {
        ENCRYPTION_KEY = cfg.encryptionKeyFile;
      }
      // lib.optionalAttrs (cfg.staticApiKeyFile != null) {
        STATIC_API_KEY = cfg.staticApiKeyFile;
      };
      environmentFile = lib.mkIf (cfg.environmentFile != null) cfg.environmentFile;
      settings = {
        APP_URL = "https://${effectiveDomain}";
        HOST = "127.0.0.1";
        PORT = cfg.port;
        TRUST_PROXY = true;
        ANALYTICS_DISABLED = true;
      }
      // lib.optionalAttrs cfg.usePostgres {
        DB_CONNECTION_STRING = "postgresql:///${config.services.pocket-id.user}?host=/run/postgresql";
        FILE_BACKEND = "database";
      }
      // cfg.settings;
    };

    systemd.services.pocket-id = {
      after = [ "sops-install-secrets.service" ] ++ lib.optionals cfg.usePostgres [ "postgresql.target" ];
      wants = [ "sops-install-secrets.service" ];
      requires = lib.optionals cfg.usePostgres [ "postgresql.target" ];
    };
  };
}
