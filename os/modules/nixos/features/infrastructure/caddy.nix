{
  config,
  lib,
  myMeta,
  pkgs,
  ...
}:

let
  cfg = config.my.features.infrastructure.caddy;

  mkTailscaleHost =
    {
      subdomain,
      port,
      reverseProxyExtraConfig ? "",
      extraConfig ? "",
    }:
    ''
      bind tailscale/${subdomain}

      tls {
        get_certificate tailscale
      }

      reverse_proxy 127.0.0.1:${toString port} {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
      ${lib.optionalString (reverseProxyExtraConfig != "") "  ${reverseProxyExtraConfig}\n"}}
      ${extraConfig}
    '';

  mkPublicHost =
    {
      port,
      extraConfig ? "",
    }:
    ''
      reverse_proxy 127.0.0.1:${toString port} {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
      }
      ${extraConfig}
    '';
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
  };

  config = lib.mkIf cfg.enable {
    _module.args = {
      myLib = {
        caddy = {
          inherit mkTailscaleHost mkPublicHost;
        };
      };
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
      email = myMeta.adminEmail;
      globalConfig = ''
        metrics {
          per_host
        }
      '';
      package = pkgs.caddy.withPlugins {
        plugins = [
          "github.com/tailscale/caddy-tailscale@v0.0.0-20250207163903-69a970c84556"
        ];
        #hash = "sha256-JergBCe1TiZY2yn/trW9e24uwVoUt0UcLzgfQ+ONpJY=";
        #hash = "sha256-Jc+bdPZus6UYszKcwaUkkoaHUek5KVjsp24wYys3AJo=";
        #hash = "sha256-OENfZRkzz1cZfXCidKRA+nSzqGODITDoKShBof5PVq4=";
        #hash = "sha256-xaEgfPyOU/QwMhcSuDTJNoER0yd2ePaF3eBnfn9Jl6I=";
        #hash = "sha256-ezLeByqXuhyKhHf4mgne4MSYtyJNgxDWBfb9I9SeMmg=";
        hash = "sha256-oMnlPAeim5h1D/zrofO+uugz6/AW+aAVEVqCt0cjCOc=";
      };

      environmentFile = cfg.tailscaleAuthFile;
    };

    systemd.tmpfiles.rules = [
      "d /var/log/caddy.nix 0750 caddy caddy -"
    ];

    systemd.services.tailscaled.environment.TS_PERMIT_CERT_UID = "caddy";

    users.groups.tsusers = { };
    systemd.services.caddy.serviceConfig.SupplementaryGroups = [ "tsusers" ];

    systemd.services.caddy = {
      reloadTriggers = lib.mkForce [ ];
      restartTriggers = [ config.services.caddy.configFile ];
      serviceConfig = {
        ProtectSystem = "strict";
        ReadWritePaths = [
          "/var/lib/caddy"
          "/var/log/caddy.nix"
        ];
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = [
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_ADMIN"
        ];
      };
    };
  };
}
