{
  config,
  lib,
  myMeta,
  pkgs,
  ...
}:

let
  cfg = config.my.features.infrastructure.caddy;

  mkAccessLogFormat = hostName: ''
    output file ${config.services.caddy.logDir}/access-${
      lib.replaceStrings [ "/" " " ] [ "_" "_" ] hostName
    }.log {
      roll_size 50mb
      roll_keep 7
      roll_keep_for 168h
    }
    format filter {
      wrap json
      fields {
        request>headers>Authorization delete
        request>headers>Cookie delete
        request>headers>X-Api-Key delete
        request>headers>Proxy-Authorization delete
        resp_headers>Set-Cookie delete
      }
    }
  '';

  renderRateLimitZone =
    zone:
    let
      matchPaths = zone.paths or [ ];
      matchMethods = zone.methods or [ ];
      hasMatch = matchPaths != [ ] || matchMethods != [ ];
    in
    ''
      zone ${zone.name} {
        ${lib.optionalString hasMatch ''
          match {
            ${lib.optionalString (matchPaths != [ ]) "path ${lib.concatStringsSep " " matchPaths}"}
            ${lib.optionalString (matchMethods != [ ]) "method ${lib.concatStringsSep " " matchMethods}"}
          }
        ''}
        key ${zone.key or "{client_ip}"}
        events ${toString zone.events}
        window ${zone.window}
      }
    '';

  mkTailscaleHost =
    {
      subdomain,
      port,
      maxBodySize ? "10MB",
      frameOptions ? "SAMEORIGIN",
      referrerPolicy ? null,
      permissionsPolicy ? "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
      extraHeaders ? "",
      reverseProxyExtraConfig ? "",
      extraConfig ? "",
    }:
    ''
      bind tailscale/${subdomain}

      tls {
        get_certificate tailscale
      }

      import security-headers-tailscale

      header {
        ${lib.optionalString (frameOptions != null) "?X-Frame-Options \"${frameOptions}\""}
        ${lib.optionalString (referrerPolicy != null) "Referrer-Policy \"${referrerPolicy}\""}
        ${lib.optionalString (permissionsPolicy != null) "?Permissions-Policy \"${permissionsPolicy}\""}
        ${extraHeaders}
      }

      ${lib.optionalString (maxBodySize != null) ''
        request_body {
          max_size ${maxBodySize}
        }
      ''}

      reverse_proxy 127.0.0.1:${toString port} {
        header_up X-Real-IP {remote_host}
        ${reverseProxyExtraConfig}
      }
      ${extraConfig}
    '';

  mkPublicHost =
    {
      port,
      maxBodySize ? "10MB",
      frameOptions ? "SAMEORIGIN",
      referrerPolicy ? null,
      permissionsPolicy ? "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
      tlsProtocols ? (if cfg.tlsMinPublic == "tls1.3" then "tls1.3" else "tls1.2 tls1.3"),
      blockProbes ? true,
      rateLimitZones ? [
        {
          name = "public_global";
          events = 300;
          window = "1m";
        }
      ],
      extraHeaders ? "",
      reverseProxyExtraConfig ? "",
      extraConfig ? "",
    }:
    ''
      tls {
        protocols ${tlsProtocols}
      }

      import security-headers-public

      header {
        ${lib.optionalString (frameOptions != null) "?X-Frame-Options \"${frameOptions}\""}
        ${lib.optionalString (referrerPolicy != null) "Referrer-Policy \"${referrerPolicy}\""}
        ${lib.optionalString (permissionsPolicy != null) "?Permissions-Policy \"${permissionsPolicy}\""}
        ${extraHeaders}
      }

      ${lib.optionalString blockProbes "import block-common-probes"}

      ${lib.optionalString (maxBodySize != null) ''
        request_body {
          max_size ${maxBodySize}
        }
      ''}

      ${lib.optionalString (cfg.rateLimit.enable && rateLimitZones != [ ]) ''
        rate_limit {
          ${lib.concatMapStringsSep "\n" renderRateLimitZone rateLimitZones}
        }
      ''}

      reverse_proxy 127.0.0.1:${toString port} {
        header_up X-Real-IP {remote_host}
        ${reverseProxyExtraConfig}
      }
      ${extraConfig}
    '';

  adminDirective =
    if cfg.adminApi == "off" then
      "admin off"
    else if cfg.adminApi == "unix" then
      "admin unix//run/caddy/admin.sock"
    else
      "admin localhost:2019";

  needsTailscaleBindForMetrics = cfg.metrics.enable && cfg.metrics.listenAddress != "127.0.0.1";
in
{
  options.my.features.infrastructure.caddy = {
    enable = lib.mkEnableOption "Global Caddy instance with Tailscale";

    openPublicPorts = lib.mkEnableOption "Ouvrir les ports HTTP/HTTPS (80/443) sur le pare-feu pour les hôtes publics";

    tailscaleAuthFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to sops-nix secret file containing TS_AUTHKEY";
      default = config.sops.secrets.tailscale-key.path;
    };

    adminApi = lib.mkOption {
      type = lib.types.enum [
        "off"
        "unix"
        "localhost"
      ];
      default = "off";
      description = "Mode d'exposition de l'API d'administration Caddy ('off' recommandé pour la sécurité maximale).";
    };

    metrics = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Exposer les métriques Prometheus sur un listener dédié en lecture seule.";
      };

      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = config.my.features.infrastructure.observability.scrapeAddress or "127.0.0.1";
        description = "Adresse d'écoute du endpoint Prometheus Caddy en lecture seule.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 2020;
        description = "Port TCP du endpoint Prometheus Caddy en lecture seule.";
      };
    };

    rateLimit = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Compiler Caddy avec le plugin mholt/caddy-ratelimit pour le rate limiting par IP/route.";
      };
    };

    strictSniHost = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Imposer la correspondance stricte entre le SNI TLS et l'en-tête HTTP Host (anti-domain-fronting).";
    };

    trustedProxies = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Liste d'IP/CIDR de proxys de confiance en amont (ex: Cloudflare). Vide si exposition directe.";
    };

    tlsMinPublic = lib.mkOption {
      type = lib.types.enum [
        "tls1.2"
        "tls1.3"
      ];
      default = "tls1.3";
      description = "Version TLS minimale imposée par défaut sur les hôtes publics.";
    };

    enableCrowdsec = lib.mkOption {
      type = lib.types.bool;
      default = cfg.openPublicPorts;
      description = "Activer automatiquement CrowdSec et son firewall bouncer nftables pour protéger Caddy.";
    };
  };

  config = lib.mkIf cfg.enable {
    _module.args = {
      myLib = {
        caddy = {
          inherit
            mkAccessLogFormat
            mkTailscaleHost
            mkPublicHost
            ;
        };
      };
    };

    my.features.infrastructure.security = {
      crowdsec.enable = lib.mkIf cfg.enableCrowdsec (lib.mkDefault true);
      fail2ban.enableCaddyJail = lib.mkIf cfg.openPublicPorts (lib.mkDefault true);
    };

    networking.firewall = lib.mkIf cfg.openPublicPorts {
      allowedTCPPorts = [
        80
        443
      ];
      allowedUDPPorts = [ 443 ];
    };

    services.caddy = {
      enable = true;
      enableReload = cfg.adminApi != "off";
      email = myMeta.adminEmail;

      globalConfig = ''
        ${adminDirective}
        ${lib.optionalString (!cfg.openPublicPorts) "auto_https disable_redirects"}
        ${lib.optionalString cfg.rateLimit.enable "order rate_limit before basic_auth"}
        ${lib.optionalString cfg.metrics.enable ''
          metrics {
            per_host
          }
        ''}
        servers {
          timeouts {
            read_header 10s
            read_body_idle 15s
            idle 2m
          }
          max_header_size 16KiB
          ${lib.optionalString cfg.strictSniHost "strict_sni_host on"}
          ${lib.optionalString (
            cfg.trustedProxies != [ ]
          ) "trusted_proxies static ${lib.concatStringsSep " " cfg.trustedProxies}"}
        }
      '';

      extraConfig = ''
        (security-headers-common) {
          header {
            -Server
            -X-Powered-By
            -Via
            X-Content-Type-Options "nosniff"
            ?Referrer-Policy "strict-origin-when-cross-origin"
            ?X-Permitted-Cross-Domain-Policies "none"
          }
          handle_errors {
            header -Server
            respond "{err.status_code} {err.status_text}" {err.status_code}
          }
        }

        (security-headers-public) {
          import security-headers-common
          header {
            >Strict-Transport-Security "max-age=31536000; includeSubDomains"
          }
        }

        (security-headers-tailscale) {
          import security-headers-common
          header {
            >Strict-Transport-Security "max-age=31536000"
          }
        }

        (block-common-probes) {
          @probes {
            path *.php *.asp *.aspx *.jsp *.cgi *.bak *.sql *.env
            path /.env* /.git* /.svn* /.hg* /.htaccess /.htpasswd /.DS_Store
            path /wp-admin* /wp-login* /wp-content* /wp-includes* /xmlrpc.php
            path /phpmyadmin* /pma* /adminer* /cgi-bin/* /vendor/phpunit/*
          }
          respond @probes 404 {
            close
          }
        }
      '';

      virtualHosts."http://${cfg.metrics.listenAddress}:${toString cfg.metrics.port}" =
        lib.mkIf cfg.metrics.enable
          {
            listenAddresses = [ cfg.metrics.listenAddress ];
            logFormat = null;
            extraConfig = ''
              metrics /metrics
            '';
          };

      package = pkgs.caddy.withPlugins {
        plugins = [
          "github.com/tailscale/caddy-tailscale@v0.0.0-20250207163903-69a970c84556"
        ]
        ++ lib.optional cfg.rateLimit.enable "github.com/mholt/caddy-ratelimit@v0.1.1-0.20260612195517-5625512f24f6";
        hash =
          if cfg.rateLimit.enable then
            "sha256-rlEeBpggk5aXkgme1eDsZFemiUcrNIOo7B7fJAyEEw4="
          else
            "sha256-oMnlPAeim5h1D/zrofO+uugz6/AW+aAVEVqCt0cjCOc=";
      };

      environmentFile = cfg.tailscaleAuthFile;
    };

    systemd.tmpfiles.rules = [
      "d /var/log/caddy 0750 caddy caddy -"
    ];

    systemd.services.tailscaled.environment.TS_PERMIT_CERT_UID = "caddy";

    users.groups.tsusers = { };

    systemd.services.caddy = {
      after = lib.optionals needsTailscaleBindForMetrics [
        "tailscaled.service"
        "network-online.target"
      ];
      wants = lib.optionals needsTailscaleBindForMetrics [
        "tailscaled.service"
        "network-online.target"
      ];
      serviceConfig = {
        SupplementaryGroups = [ "tsusers" ];
        FreeBind = lib.mkIf needsTailscaleBindForMetrics true;
        RuntimeDirectory = lib.mkIf (cfg.adminApi == "unix") [ "caddy" ];
        ProtectSystem = "strict";
        ReadWritePaths = [
          "/var/lib/caddy"
          "/var/log/caddy"
        ];
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        NoNewPrivileges = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
        UMask = "0027";
        CapabilityBoundingSet = lib.mkForce [ "CAP_NET_BIND_SERVICE" ];
        AmbientCapabilities = lib.mkForce [ "CAP_NET_BIND_SERVICE" ];
      };
    };
  };
}
