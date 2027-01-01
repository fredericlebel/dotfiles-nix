{
  config,
  inputs,
  lib,
  myLib,
  myMeta,
  pkgs,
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

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.pocket-id;
      description = "Paquet Pocket ID utilisé (v3 via nixpkgs-unstable par défaut).";
    };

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

    restrictAdminToPrivateNetworks = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Bloquer `/api/admin/*` (HTTP 403) depuis Internet au niveau de Caddy et n'autoriser que `adminAllowedRanges` (loopback + Tailscale).";
    };

    adminAllowedRanges = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "127.0.0.1/32"
        "::1/128"
        "100.64.0.0/10"
        "fd7a:115c:a1e0::/48"
      ];
      description = "Plages IP autorisées à accéder à `/api/admin/*` lorsque `restrictAdminToPrivateNetworks = true`.";
    };

    disableExternalLookups = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Désactiver toutes les requêtes sortantes de télémétrie et métadonnées (analytics, version check, FIDO MDS/CMDS, bibliothèque d'icônes).";
    };

    disableOutboundSSRF = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Verrouiller à 'none' toutes les variables OUTBOUND_ALLOWED_HOSTS_* pour empêcher tout rebond SSRF.";
    };

    restrictOutboundNetwork = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Bloquer tout trafic IP sortant du service pocket-id au niveau systemd (`IPAddressDeny=any`, `IPAddressAllow=localhost`). Désactiver si SMTP ou FIDO MDS en ligne est requis.";
    };

    uiConfigDisabled = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Verrouiller la configuration UI Pocket ID en lecture seule (`UI_CONFIG_DISABLED`).";
    };

    auditLogRetentionDays = lib.mkOption {
      type = lib.types.int;
      default = 180;
      description = "Durée de rétention des journaux d'audit Pocket ID (en jours).";
    };

    logJson = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Émettre les logs applicatifs Pocket ID au format JSON structuré.";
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
        adminRestrictionConfig = lib.optionalString cfg.restrictAdminToPrivateNetworks ''
          @admin_outside {
            path /api/admin/*
            not client_ip ${lib.concatStringsSep " " cfg.adminAllowedRanges}
          }
          respond @admin_outside 403 {
            close
          }
        '';
        sensitiveAuthPaths = [
          "/api/webauthn/*"
          "/api/oidc/*"
          "/api/one-time-access-token*"
          "/api/signup*"
          "/api/device-login*"
        ];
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
                  events = 600;
                  window = "1m";
                }
                {
                  name = "pocket_id_api";
                  paths = [ "/api/*" ];
                  events = 120;
                  window = "1m";
                }
                {
                  name = "pocket_id_auth_burst";
                  paths = sensitiveAuthPaths;
                  events = 10;
                  window = "10s";
                }
                {
                  name = "pocket_id_auth_sustained";
                  paths = sensitiveAuthPaths;
                  events = 30;
                  window = "1m";
                }
              ];
              reverseProxyExtraConfig = pocketIdProxyConfig;
              extraConfig = adminRestrictionConfig;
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
      inherit (cfg) package;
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
        CACHE_PATH = "${config.services.pocket-id.dataDir}/cache";
        AUDIT_LOG_RETENTION_DAYS = cfg.auditLogRetentionDays;
        LOG_JSON = cfg.logJson;
        UI_CONFIG_DISABLED = cfg.uiConfigDisabled;
      }
      // lib.optionalAttrs cfg.disableExternalLookups {
        ANALYTICS_DISABLED = true;
        VERSION_CHECK_DISABLED = true;
        FIDO_MDS_URL = "disabled";
        FIDO_CMDS_URL = "disabled";
        ICON_LIBRARY_URL = "disabled";
      }
      // lib.optionalAttrs cfg.disableOutboundSSRF {
        OUTBOUND_ALLOWED_HOSTS_CLIENT_LOGO = "none";
        OUTBOUND_ALLOWED_HOSTS_CLIENT_METADATA = "none";
        OUTBOUND_ALLOWED_HOSTS_SCIM = "none";
        OUTBOUND_ALLOWED_HOSTS_BACKCHANNEL_LOGOUT = "none";
        OUTBOUND_ALLOWED_HOSTS_FEDERATED_JWKS = "none";
        OUTBOUND_ALLOWED_HOSTS_LDAP_PICTURE = "none";
        OUTBOUND_ALLOWED_HOSTS_APPLICATION_IMAGE = "none";
      }
      // lib.optionalAttrs cfg.usePostgres {
        DB_CONNECTION_STRING = "postgresql:///${config.services.pocket-id.user}?host=/run/postgresql";
        FILE_BACKEND = "database";
      }
      // cfg.settings;
    };

    systemd.tmpfiles.rules = [
      "z ${config.services.pocket-id.dataDir} 0700 ${config.services.pocket-id.user} ${config.services.pocket-id.group} -"
      "d ${config.services.pocket-id.dataDir}/cache 0700 ${config.services.pocket-id.user} ${config.services.pocket-id.group} -"
    ];

    systemd.services.pocket-id = {
      after = [ "sops-install-secrets.service" ] ++ lib.optionals cfg.usePostgres [ "postgresql.target" ];
      wants = [ "sops-install-secrets.service" ];
      requires = lib.optionals cfg.usePostgres [ "postgresql.target" ];
      serviceConfig = lib.mkIf cfg.restrictOutboundNetwork {
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
      };
    };
  };
}
