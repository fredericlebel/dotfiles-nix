{
  config,
  lib,
  myLib,
  myMeta,
  pkgs,
  ...
}:

let
  cfg = config.my.features.infrastructure.home-assistant;
  internalDomain = "${cfg.subdomain}.${myMeta.connectivity.tailnet}";
in
{
  imports = [
    ./eufy.nix
  ];

  options.my.features.infrastructure.home-assistant = {
    enable = lib.mkEnableOption "Enable Home Assistant (Containerized with Caddy/Tailscale)";

    subdomain = lib.mkOption {
      type = lib.types.str;
      default = myMeta.subdomain;
      description = "Le sous-domaine utilisé pour l'identité réseau (Tailscale).";
    };

    version = lib.mkOption {
      type = lib.types.str;
      # renovate: datasource=docker depName=ghcr.io/home-assistant/home-assistant
      default = "2026.12.2";
      description = "Version / tag de l'image de conteneur Home Assistant.";
    };
  };

  config = lib.mkIf cfg.enable {

    my.features.infrastructure.caddy.enable = true;

    services.tailscale = {
      enable = true;
      extraUpFlags = [ "--accept-routes" ];
    };

    services.caddy.virtualHosts."${internalDomain}" = {
      logFormat = myLib.caddy.mkAccessLogFormat internalDomain;
      extraConfig = myLib.caddy.mkTailscaleHost {
        inherit (cfg) subdomain;
        port = 8123;
        maxBodySize = "50MB";
        permissionsPolicy = "camera=(), microphone=(self), geolocation=(), payment=(), usb=()";
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/home-assistant 0755 root root -"
    ];

    virtualisation.podman.defaultNetwork.settings.dns_enabled = true;

    virtualisation.oci-containers = {
      backend = "podman";
      containers.home-assistant = {
        image = "ghcr.io/home-assistant/home-assistant:${cfg.version}";
        ports = [ "127.0.0.1:8123:8123" ];
        volumes = [
          "/var/lib/home-assistant:/config"
        ];
        environment.TZ = "America/Toronto";
      };
    };

    environment.systemPackages = [ pkgs.home-assistant-cli ];
  };
}
