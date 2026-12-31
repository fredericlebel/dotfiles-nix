{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.features.infrastructure.security.crowdsec;
  capiCredentialsPath = "/var/lib/crowdsec/state/online_api_credentials.yaml";
  needsTailscaleBind = cfg.prometheusListenAddr != "127.0.0.1";
in
{
  options.my.features.infrastructure.security.crowdsec = {
    enable = lib.mkEnableOption "CrowdSec Security Engine et Firewall Bouncer nftables";

    enableCaddyAcquisition = lib.mkOption {
      type = lib.types.bool;
      default = config.services.caddy.enable;
      description = "Analyser les logs JSON d'accès Caddy avec les collections HTTP/Caddy de CrowdSec.";
    };

    enableSshAcquisition = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Analyser les journaux SSHD via systemd-journald dans CrowdSec.";
    };

    firewallBouncer = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Activer le firewall bouncer nftables pour bloquer les IP malveillantes au niveau noyau.";
    };

    prometheusListenAddr = lib.mkOption {
      type = lib.types.str;
      default = config.my.features.infrastructure.observability.scrapeAddress or "127.0.0.1";
      description = "Adresse d'écoute de l'exporteur Prometheus intégré de CrowdSec.";
    };

    prometheusPort = lib.mkOption {
      type = lib.types.port;
      default = 6060;
      description = "Port TCP de l'exporteur Prometheus intégré de CrowdSec.";
    };

    consoleTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin optionnel vers un secret SOPS contenant le jeton d'enrôlement CrowdSec Console.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Contourne le module amont crowdsec-firewall-bouncer.nix de nixpkgs qui appelle
    # `cscli` sans `-c` (et lit donc /etc/crowdsec/config.yaml par défaut).
    environment.etc."crowdsec/config.yaml".source =
      (pkgs.formats.yaml { }).generate "crowdsec.yaml"
        config.services.crowdsec.settings.general;

    services.crowdsec = {
      enable = true;
      autoUpdateService = true;

      hub.collections = [
        "crowdsecurity/linux"
        "crowdsecurity/sshd"
      ]
      ++ lib.optionals cfg.enableCaddyAcquisition [
        "crowdsecurity/caddy"
        "crowdsecurity/http-cve"
        "crowdsecurity/base-http-scenarios"
      ];

      localConfig = {
        acquisitions =
          lib.optionals cfg.enableCaddyAcquisition [
            {
              filenames = [ "${config.services.caddy.logDir}/access-*.log" ];
              labels.type = "caddy";
            }
          ]
          ++ lib.optionals cfg.enableSshAcquisition [
            {
              source = "journalctl";
              journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
              labels.type = "syslog";
            }
          ];

        parsers.s02Enrich = [
          {
            name = "my/tailscale-and-loopback-whitelist";
            description = "Ne jamais bannir les adresses loopback ni le réseau Tailscale";
            whitelist = {
              reason = "Loopback et réseau privé Tailscale";
              ip = [
                "127.0.0.1"
                "::1"
              ];
              cidr = [
                "127.0.0.0/8"
                "100.64.0.0/10"
                "fd7a:115c:a1e0::/48"
              ];
            };
          }
        ];
      };

      settings = {
        lapi.credentialsFile = "/var/lib/crowdsec/state/local_api_credentials.yaml";
        # Note : laissé à null pour contourner le bug de syntaxe `grep ... ]` dans le script
        # crowdsec-setup amont de nixpkgs ; l'enregistrement CAPI idempotent est assuré par
        # crowdsec-capi-register.service ci-dessous.
        capi.credentialsFile = null;
        console.tokenFile = lib.mkIf (cfg.consoleTokenFile != null) cfg.consoleTokenFile;

        general = {
          api.server = {
            enable = true;
            listen_uri = "127.0.0.1:8080";
            online_client = {
              sharing = true;
              pull = {
                community = true;
                blocklists = true;
              };
              credentials_path = capiCredentialsPath;
            };
          };
          prometheus = {
            enabled = true;
            level = "full";
            listen_addr = cfg.prometheusListenAddr;
            listen_port = cfg.prometheusPort;
          };
        };
      };
    };

    users.users.crowdsec.extraGroups = lib.optionals cfg.enableCaddyAcquisition [ "caddy" ];

    # Si systemd avait migré /var/lib/crowdsec* vers /var/lib/private/* (via DynamicUser=true),
    # restaure de vrais répertoires sous /var/lib/ pour permettre l'usage interactif de `sudo cscli`.
    system.activationScripts.crowdsec-restore-statedir = {
      deps = [ "users" ];
      text = ''
        for dir in crowdsec crowdsec-firewall-bouncer-register; do
          if [ -L "/var/lib/$dir" ] && [ -d "/var/lib/private/$dir" ]; then
            rm -f "/var/lib/$dir"
            mv "/var/lib/private/$dir" "/var/lib/$dir"
            chown -R ${config.services.crowdsec.user}:${config.services.crowdsec.group} "/var/lib/$dir"
            chmod 0750 "/var/lib/$dir"
          fi
        done
      '';
    };

    # Enregistrement CAPI idempotent (pull de la blocklist communautaire CrowdSec)
    systemd.services.crowdsec-capi-register = {
      description = "Enregistrement idempotent CrowdSec CAPI (blocklist communautaire)";
      after = [
        "network-online.target"
        "systemd-tmpfiles-setup.service"
      ];
      wants = [ "network-online.target" ];
      before = [ "crowdsec.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [
        pkgs.coreutils
        pkgs.gnugrep
      ];
      serviceConfig = {
        Type = "oneshot";
        User = config.services.crowdsec.user;
        Group = config.services.crowdsec.group;
        ReadWritePaths = [
          "/var/lib/crowdsec"
          "/etc/crowdsec"
        ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
      script = ''
        set -euo pipefail
        mkdir -p /var/lib/crowdsec/state
        if [ ! -s "${capiCredentialsPath}" ] || ! grep -q '^password:' "${capiCredentialsPath}"; then
          if ! ${lib.getExe' config.services.crowdsec.package "cscli"} -c /etc/crowdsec/config.yaml capi register; then
            echo "Avertissement : échec de l'enregistrement CAPI CrowdSec (hors ligne ?), poursuite en mode LAPI local." >&2
          fi
        fi
      '';
    };

    systemd.services.crowdsec-update-hub.serviceConfig = {
      DynamicUser = lib.mkForce false;
    };

    systemd.services.crowdsec = {
      after = [
        "crowdsec-capi-register.service"
      ]
      ++ lib.optionals cfg.enableCaddyAcquisition [ "caddy.service" ]
      ++ lib.optionals needsTailscaleBind [
        "tailscaled.service"
        "network-online.target"
      ];
      wants = [
        "crowdsec-capi-register.service"
      ]
      ++ lib.optionals cfg.enableCaddyAcquisition [ "caddy.service" ]
      ++ lib.optionals needsTailscaleBind [
        "tailscaled.service"
        "network-online.target"
      ];
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        # Requis pour que le groupe supplémentaire `caddy` puisse lire /var/log/caddy (0750/0640)
        PrivateUsers = lib.mkIf cfg.enableCaddyAcquisition (lib.mkForce false);
        SupplementaryGroups = lib.optionals cfg.enableCaddyAcquisition [ "caddy" ];
        ReadOnlyPaths = lib.optionals cfg.enableCaddyAcquisition [ config.services.caddy.logDir ];
        FreeBind = lib.mkIf needsTailscaleBind true;
      };
    };

    services.crowdsec-firewall-bouncer = lib.mkIf cfg.firewallBouncer {
      enable = true;
      registerBouncer.enable = true;
      createRulesets = true;
      settings = {
        mode = "nftables";
        update_frequency = "10s";
      };
    };

    systemd.services.crowdsec-firewall-bouncer-register = lib.mkIf cfg.firewallBouncer {
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        StateDirectory = lib.mkForce "crowdsec-firewall-bouncer-register";
        ProtectSystem = "strict";
        PrivateTmp = true;
        NoNewPrivileges = true;
        ReadWritePaths = [
          "/var/lib/crowdsec"
          "/etc/crowdsec"
        ];
      };
    };

    systemd.services.crowdsec-firewall-bouncer = lib.mkIf cfg.firewallBouncer {
      after = [
        "nftables.service"
        "crowdsec.service"
        "crowdsec-firewall-bouncer-register.service"
      ];
    };
  };
}
