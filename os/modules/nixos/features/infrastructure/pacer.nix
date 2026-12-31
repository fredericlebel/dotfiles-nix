{
  config,
  lib,
  myLib,
  myMeta,
  pkgs,
  ...
}:
let
  cfg = config.my.features.infrastructure.pacer;
  internalDomain = "${cfg.subdomain}.${myMeta.connectivity.tailnet}";
  dataDir = "${cfg.stateDir}/data";
  srcDir = "${cfg.stateDir}/src";
  sshDir = "${cfg.stateDir}/.ssh";
  knownHostsFile = "${sshDir}/known_hosts";

  sshKeyCheckOpt =
    if cfg.forgejoSshHostKey != null then
      "StrictHostKeyChecking=yes"
    else
      "StrictHostKeyChecking=accept-new";

  gitSshCommand = "${pkgs.openssh}/bin/ssh -i ${toString cfg.sshKeyFile} -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o IdentitiesOnly=yes -o ${sshKeyCheckOpt} -o UserKnownHostsFile=${knownHostsFile}";

  prepareKnownHosts =
    if cfg.forgejoSshHostKey != null then
      ''
        tmp_kh=$(mktemp "${sshDir}/known_hosts.XXXXXX")
        printf '[%s]:%s %s\n' \
          "${cfg.forgejoSshHost}" \
          "${toString cfg.forgejoSshPort}" \
          "${cfg.forgejoSshHostKey}" > "$tmp_kh"
        chmod 0600 "$tmp_kh"
        mv -f "$tmp_kh" "${knownHostsFile}"
      ''
    else
      ''
        (
          flock -w 30 9
          touch "${knownHostsFile}"
          chmod 0600 "${knownHostsFile}"
        ) 9>"${sshDir}/.known_hosts.lock"
      '';

  waitForForgejoSsh = ''
    for _ in $(seq 1 30); do
      if ssh-keyscan -T 2 -p "${toString cfg.forgejoSshPort}" "${cfg.forgejoSshHost}" >/dev/null 2>&1; then
        break
      fi
      sleep 2
    done
  '';

  syncAppRepoScript = pkgs.writeShellApplication {
    name = "pacer-sync-src";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.openssh
      pkgs.util-linux
    ];
    text = ''
      export GIT_SSH_COMMAND="${gitSshCommand}"

      ${prepareKnownHosts}

      if [ ! -d "${srcDir}/.git" ]; then
        git -C "${srcDir}" init -b "${cfg.appBranch}"
        git -C "${srcDir}" remote add origin "${cfg.appRepoUrl}"
      else
        git -C "${srcDir}" remote set-url origin "${cfg.appRepoUrl}"
      fi

      (
        flock -w 60 9
        git -C "${srcDir}" fetch origin "${cfg.appBranch}"
      ) 9>"${sshDir}/.known_hosts.lock"
      git -C "${srcDir}" checkout -B "${cfg.appBranch}" "origin/${cfg.appBranch}"
      git -C "${srcDir}" reset --hard "origin/${cfg.appBranch}"
    '';
  };

  buildImageScript = pkgs.writeShellApplication {
    name = "pacer-build-image";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssh
      pkgs.podman
      pkgs.util-linux
    ];
    text = ''
      ${waitForForgejoSsh}

      runuser -u pacer -- "${lib.getExe syncAppRepoScript}"

      export TMPDIR="/var/tmp"
      podman build \
        -t "${cfg.image}" \
        -f "${srcDir}/${cfg.containerfile}" \
        "${srcDir}"
    '';
  };
in
{
  options.my.features.infrastructure.pacer = {
    enable = lib.mkEnableOption "Serveur Full-MCP HTTP Pacer (Podman OCI, Caddy/Tailscale, secrets SOPS et sync Git isolée)";

    subdomain = lib.mkOption {
      type = lib.types.str;
      default = "pacer";
      description = "Sous-domaine Tailscale utilisé pour exposer Pacer via Caddy.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8765;
      description = "Port d'écoute loopback sur l'hôte (127.0.0.1) utilisé par Caddy.";
    };

    containerPort = lib.mkOption {
      type = lib.types.port;
      default = 8765;
      description = "Port d'écoute interne exposé par le conteneur Pacer.";
    };

    image = lib.mkOption {
      type = lib.types.str;
      default = "localhost/pacer-mcp:latest";
      description = "Nom et tag de l'image OCI locale construite sur l'hôte.";
    };

    uid = lib.mkOption {
      type = lib.types.int;
      default = 10001;
      description = "UID fixe partagé entre l'utilisateur système pacer et le conteneur OCI (aligné sur le Containerfile).";
    };

    gid = lib.mkOption {
      type = lib.types.int;
      default = 10001;
      description = "GID fixe partagé entre le groupe système pacer et le conteneur OCI (aligné sur le Containerfile).";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/pacer";
      description = "Répertoire racine d'état sur l'hôte (contient data/, src/ et .ssh/).";
    };

    containerDataDir = lib.mkOption {
      type = lib.types.str;
      default = "/data";
      description = "Point de montage du répertoire de données athlète à l'intérieur du conteneur.";
    };

    forgejoSshHost = lib.mkOption {
      type = lib.types.str;
      default = "${config.networking.hostName}.${myMeta.connectivity.tailnet}";
      description = "Nom d'hôte SSH de Forgejo pour les dépôts pacer et pacer-data.";
    };

    forgejoSshPort = lib.mkOption {
      type = lib.types.port;
      default = 2222;
      description = "Port SSH de Forgejo.";
    };

    forgejoSshHostKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Clé publique hôte SSH de Forgejo (optionnelle ; si renseignée, active StrictHostKeyChecking=yes).";
    };

    appRepoUrl = lib.mkOption {
      type = lib.types.str;
      default = "ssh://git@${cfg.forgejoSshHost}:${toString cfg.forgejoSshPort}/flebel/pacer.git";
      description = "URL Git SSH du dépôt applicatif Pacer (contenant le Containerfile).";
    };

    appBranch = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "Branche Git suivie pour construire l'image Pacer.";
    };

    containerfile = lib.mkOption {
      type = lib.types.str;
      default = "Containerfile";
      description = "Chemin relatif du Containerfile dans le dépôt applicatif Pacer.";
    };

    dataRepoUrl = lib.mkOption {
      type = lib.types.str;
      default = "ssh://git@${cfg.forgejoSshHost}:${toString cfg.forgejoSshPort}/flebel/pacer-data.git";
      description = "URL Git SSH du dépôt privé des données athlète (pacer-data).";
    };

    dataBranch = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "Branche Git synchronisée pour les données athlète.";
    };

    gitAuthorName = lib.mkOption {
      type = lib.types.str;
      default = "Pacer Sync (${config.networking.hostName})";
      description = "Nom d'auteur Git utilisé lors des commits automatiques de pacer-data.";
    };

    gitAuthorEmail = lib.mkOption {
      type = lib.types.str;
      default = "pacer@${myMeta.connectivity.rootDomain}";
      description = "Adresse courriel Git utilisée lors des commits automatiques de pacer-data.";
    };

    syncInterval = lib.mkOption {
      type = lib.types.str;
      default = "15min";
      description = "Intervalle du timer systemd pacer-data-sync.";
    };

    allowedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        internalDomain
        "127.0.0.1"
        "localhost"
      ];
      description = "Liste des hôtes autorisés transmis via PACER_MCP_ALLOWED_HOSTS.";
    };

    oidc = {
      enable = lib.mkEnableOption "Authentification OAuth 2.1 / OIDC (Pocket ID, JWKS + RFC 9728) pour Pacer";

      issuer = lib.mkOption {
        type = lib.types.str;
        default = "https://id.${myMeta.connectivity.rootDomain}";
        description = "URL de l'émetteur OIDC (PACER_OIDC_ISSUER, ex: https://id.opval.com).";
      };

      resourceUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://${internalDomain}/mcp";
        description = "URL canonique de la ressource protégée MCP sans '/' final (PACER_MCP_RESOURCE_URL).";
      };

      allowedSubjects = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Liste des UUID sujets OIDC autorisés (PACER_OIDC_ALLOWED_SUBJECTS, verrou mono-athlète obligatoire, fail-closed).";
      };
    };

    readOnlyRoot = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Monter le système de fichiers racine du conteneur en lecture seule (--read-only avec tmpfs /tmp).";
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Variables d'environnement supplémentaires passées au conteneur Pacer.";
    };

    extraOptions = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Options Podman supplémentaires passées au conteneur Pacer.";
    };

    mcpAuthTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers le secret SOPS contenant le Bearer token MCP (monté dans /run/secrets/pacer_mcp_auth_token).";
    };

    intervalsApiKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers le secret SOPS contenant la clé API Intervals.icu (monté dans /run/secrets/pacer_intervals_api_key).";
    };

    intervalsAthleteIdFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers le secret SOPS contenant l'identifiant athlète Intervals.icu (monté dans /run/secrets/pacer_intervals_athlete_id).";
    };

    sshKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Chemin vers la clé privée SSH SOPS pour Forgejo (utilisée uniquement sur l'hôte, jamais montée dans le conteneur).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.mcpAuthTokenFile != null || cfg.oidc.enable;
        message = "Au moins une méthode d'authentification doit être configurée sur my.features.infrastructure.pacer (mcpAuthTokenFile et/ou oidc.enable).";
      }
      {
        assertion = !cfg.oidc.enable || cfg.oidc.issuer != "";
        message = "my.features.infrastructure.pacer.oidc.issuer doit être défini lorsque oidc.enable = true.";
      }
      {
        assertion =
          !cfg.oidc.enable || (cfg.oidc.resourceUrl != "" && !(lib.hasSuffix "/" cfg.oidc.resourceUrl));
        message = "my.features.infrastructure.pacer.oidc.resourceUrl doit être défini sans '/' final lorsque oidc.enable = true.";
      }
      {
        assertion = !cfg.oidc.enable || cfg.oidc.allowedSubjects != [ ];
        message = "my.features.infrastructure.pacer.oidc.allowedSubjects doit contenir au moins un sujet OIDC (verrou mono-athlète fail-closed).";
      }
      {
        assertion = cfg.intervalsApiKeyFile != null;
        message = "my.features.infrastructure.pacer.intervalsApiKeyFile doit être défini (ex: via un secret SOPS).";
      }
      {
        assertion = cfg.intervalsAthleteIdFile != null;
        message = "my.features.infrastructure.pacer.intervalsAthleteIdFile doit être défini (ex: via un secret SOPS).";
      }
      {
        assertion = cfg.sshKeyFile != null;
        message = "my.features.infrastructure.pacer.sshKeyFile doit être défini (ex: via un secret SOPS).";
      }
    ];

    # 1. Reverse Proxy Caddy privé sur le Tailnet
    my.features.infrastructure.caddy.enable = true;

    services.caddy.virtualHosts."${internalDomain}" = {
      logFormat = myLib.caddy.mkAccessLogFormat internalDomain;
      extraConfig = myLib.caddy.mkTailscaleHost {
        inherit (cfg) subdomain port;
        maxBodySize = "10MB";
        frameOptions = "DENY";
        reverseProxyExtraConfig = "flush_interval -1";
      };
    };

    # 2. Utilisateur système dédié (évite toute collision avec l'UID 1000) et répertoires d'état
    users.groups.pacer = {
      inherit (cfg) gid;
    };

    users.users.pacer = {
      isSystemUser = true;
      group = "pacer";
      inherit (cfg) uid;
      home = cfg.stateDir;
      createHome = false;
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0750 pacer pacer -"
      "d ${dataDir} 0750 pacer pacer -"
      "d ${srcDir} 0750 pacer pacer -"
      "d ${sshDir} 0700 pacer pacer -"
    ];

    # 3. Build local de l'image OCI depuis Forgejo (initialisation auto si absente + rebuild manuel)
    systemd.services.pacer-init-image = {
      description = "Initialisation de l'image OCI locale Pacer si absente";
      after = [
        "network-online.target"
        "sops-install-secrets.service"
        "podman-forgejo.service"
      ];
      wants = [
        "network-online.target"
        "sops-install-secrets.service"
      ];
      before = [ "podman-pacer.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        TimeoutStartSec = "15min";
      };
      script = ''
        set -euo pipefail

        if ${pkgs.podman}/bin/podman image exists "${cfg.image}"; then
          echo "Image ${cfg.image} déjà présente localement, build ignoré."
          exit 0
        fi

        echo "Image ${cfg.image} absente, construction initiale depuis ${cfg.appRepoUrl}..."
        "${lib.getExe buildImageScript}"
      '';
    };

    systemd.services.pacer-build = {
      description = "Mise à jour et reconstruction locale de l'image OCI Pacer";
      after = [
        "network-online.target"
        "sops-install-secrets.service"
        "podman-forgejo.service"
      ];
      wants = [
        "network-online.target"
        "sops-install-secrets.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        TimeoutStartSec = "15min";
      };
      script = ''
        set -euo pipefail

        "${lib.getExe buildImageScript}"
        ${pkgs.systemd}/bin/systemctl try-restart podman-pacer.service
      '';
    };

    # 4. Conteneur OCI Podman (secrets en mémoire lecture seule, aucune clé SSH montée)
    virtualisation.podman.enable = true;

    virtualisation.oci-containers = {
      backend = "podman";
      containers.pacer = {
        inherit (cfg) image;
        pull = "never";
        user = "${toString cfg.uid}:${toString cfg.gid}";
        ports = [
          "127.0.0.1:${toString cfg.port}:${toString cfg.containerPort}"
        ];
        volumes = [
          "${dataDir}:${cfg.containerDataDir}"
        ]
        ++ lib.optional (
          cfg.mcpAuthTokenFile != null
        ) "${cfg.mcpAuthTokenFile}:/run/secrets/pacer_mcp_auth_token:ro"
        ++ lib.optional (
          cfg.intervalsApiKeyFile != null
        ) "${cfg.intervalsApiKeyFile}:/run/secrets/pacer_intervals_api_key:ro"
        ++ lib.optional (
          cfg.intervalsAthleteIdFile != null
        ) "${cfg.intervalsAthleteIdFile}:/run/secrets/pacer_intervals_athlete_id:ro";
        environment = {
          PACER_DATA_DIR = cfg.containerDataDir;
          INTERVALS_API_KEY_FILE = "/run/secrets/pacer_intervals_api_key";
          INTERVALS_ATHLETE_ID_FILE = "/run/secrets/pacer_intervals_athlete_id";
          PACER_MCP_ALLOWED_HOSTS = lib.concatStringsSep "," cfg.allowedHosts;
          PYTHONDONTWRITEBYTECODE = "1";
          TZ = "America/Toronto";
        }
        // lib.optionalAttrs (cfg.mcpAuthTokenFile != null) {
          PACER_MCP_AUTH_TOKEN_FILE = "/run/secrets/pacer_mcp_auth_token";
        }
        // lib.optionalAttrs cfg.oidc.enable {
          PACER_OIDC_ISSUER = cfg.oidc.issuer;
          PACER_MCP_RESOURCE_URL = cfg.oidc.resourceUrl;
          PACER_OIDC_ALLOWED_SUBJECTS = lib.concatStringsSep "," cfg.oidc.allowedSubjects;
        }
        // cfg.environment;
        extraOptions = [
          "--cap-drop=ALL"
          "--security-opt=no-new-privileges:true"
          ''--health-cmd=python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:${toString cfg.containerPort}/healthz', timeout=3).read()"''
          "--health-interval=30s"
          "--health-timeout=5s"
          "--health-retries=3"
          "--health-start-period=10s"
        ]
        ++ lib.optionals cfg.readOnlyRoot [
          "--read-only"
          "--tmpfs=/tmp:rw,noexec,nosuid,size=64m"
        ]
        ++ cfg.extraOptions;
      };
    };

    systemd.services.podman-pacer = {
      after = [
        "sops-install-secrets.service"
        "pacer-init-image.service"
        "pacer-data-sync.service"
      ];
      requires = [
        "pacer-init-image.service"
      ];
      wants = [
        "sops-install-secrets.service"
        "pacer-data-sync.service"
      ];
    };

    # 5. Synchronisation Git périodique de pacer-data hors conteneur (utilisateur pacer isolé)
    systemd.services.pacer-data-sync = {
      description = "Synchronisation Git périodique des données athlète Pacer (hors conteneur)";
      after = [
        "network-online.target"
        "sops-install-secrets.service"
        "podman-forgejo.service"
        "pacer-init-image.service"
      ];
      wants = [
        "network-online.target"
        "sops-install-secrets.service"
      ];
      path = [
        pkgs.coreutils
        pkgs.git
        pkgs.openssh
        pkgs.util-linux
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "pacer";
        Group = "pacer";
        TimeoutStartSec = "5min";
        ProtectSystem = "strict";
        ReadWritePaths = [
          dataDir
          sshDir
        ];
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        NoNewPrivileges = true;
        LockPersonality = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
      };
      script = ''
        set -euo pipefail

        export GIT_SSH_COMMAND="${gitSshCommand}"

        ${waitForForgejoSsh}
        ${prepareKnownHosts}

        if [ ! -d "${dataDir}/.git" ]; then
          if [ -z "$(ls -A "${dataDir}")" ]; then
            (
              flock -w 60 9
              git clone --branch "${cfg.dataBranch}" "${cfg.dataRepoUrl}" "${dataDir}"
            ) 9>"${sshDir}/.known_hosts.lock"
          else
            tmp_repo=$(mktemp -d)
            trap 'rm -rf "$tmp_repo"' EXIT
            (
              flock -w 60 9
              git clone --branch "${cfg.dataBranch}" "${cfg.dataRepoUrl}" "$tmp_repo"
            ) 9>"${sshDir}/.known_hosts.lock"
            cp -an "$tmp_repo"/. "${dataDir}/"
            rm -rf "$tmp_repo"
            trap - EXIT
          fi
        else
          git -C "${dataDir}" remote set-url origin "${cfg.dataRepoUrl}"
        fi

        if [ -n "$(git -C "${dataDir}" ls-files -u)" ] \
          || [ -d "${dataDir}/.git/rebase-merge" ] \
          || [ -d "${dataDir}/.git/rebase-apply" ] \
          || [ -f "${dataDir}/.git/MERGE_HEAD" ]; then
          echo "Conflit ou opération Git interrompue détectée dans ${dataDir}, intervention manuelle requise." >&2
          exit 1
        fi

        git -C "${dataDir}" config user.name "${cfg.gitAuthorName}"
        git -C "${dataDir}" config user.email "${cfg.gitAuthorEmail}"

        if [ -n "$(git -C "${dataDir}" status --porcelain)" ]; then
          git -C "${dataDir}" add -A
          git -C "${dataDir}" commit -m "chore(pacer-data): sync automatique (${config.networking.hostName})"
        fi

        if ! (
          flock -w 60 9
          git -C "${dataDir}" pull --rebase origin "${cfg.dataBranch}"
        ) 9>"${sshDir}/.known_hosts.lock"; then
          if [ -d "${dataDir}/.git/rebase-merge" ] || [ -d "${dataDir}/.git/rebase-apply" ]; then
            git -C "${dataDir}" rebase --abort || true
          fi
          echo "Échec du rebase sur ${cfg.dataRepoUrl} (${cfg.dataBranch}), synchronisation annulée." >&2
          exit 1
        fi

        if [ -n "$(git -C "${dataDir}" log "origin/${cfg.dataBranch}..HEAD" --oneline)" ]; then
          (
            flock -w 60 9
            git -C "${dataDir}" push origin "${cfg.dataBranch}"
          ) 9>"${sshDir}/.known_hosts.lock"
        fi
      '';
    };

    systemd.timers.pacer-data-sync = {
      description = "Timer de synchronisation Git des données athlète Pacer";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = cfg.syncInterval;
        Persistent = true;
        RandomizedDelaySec = "30s";
      };
    };
  };
}
