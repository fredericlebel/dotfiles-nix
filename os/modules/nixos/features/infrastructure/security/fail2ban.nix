{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.features.infrastructure.security.fail2ban;
  monitoredJails = [ "ssh-iptables" ] ++ lib.optional cfg.enableCaddyJail "caddy-abuse";
in
{
  options.my.features.infrastructure.security.fail2ban = {
    enable = lib.mkEnableOption "Fail2ban Intrusion Prevention System";

    enableCaddyJail = lib.mkEnableOption "Jail Fail2ban pour les abus HTTP (429 / probes) dans les logs JSON Caddy";
  };

  config = lib.mkIf cfg.enable {
    environment.etc."fail2ban/filter.d/caddy-abuse.conf" = lib.mkIf cfg.enableCaddyJail {
      text = ''
        [Definition]
        failregex = ^.*"client_ip":"<HOST>".*"uri":"/api/[^"]*".*"status":429[,}].*$
                    ^.*"client_ip":"<HOST>".*"uri":"[^"]*(?:\.env|\.git|wp-admin|wp-login|xmlrpc\.php|phpmyadmin|adminer|/cgi-bin/|\.php)".*"status":40[134][,}].*$
        ignoreregex =
        datepattern = "ts":%%s
      '';
    };

    services.fail2ban = {
      enable = true;

      # Utilisation de nftables (plus moderne et déjà actif sur vos hôtes)
      banaction = "nftables-multiport";
      banaction-allports = "nftables-allports";

      # Ne jamais bannir loopback ni le réseau Tailscale
      ignoreIP = [
        "127.0.0.1/8"
        "::1"
        "100.64.0.0/10"
        "fd7a:115c:a1e0::/48"
      ];

      # Configuration globale
      maxretry = 5; # Bannissement après 5 tentatives échouées
      bantime = "1h"; # Temps de bannissement initial
      bantime-increment = {
        enable = true; # Augmente le temps si l IP revient souvent
        multipliers = "1 2 4 8 16 32 64";
        maxtime = "168h"; # Maximum 1 semaine
      };

      jails = {
        # Protection SSH (activée par défaut)
        ssh-iptables = ''
          enabled  = true
          filter   = sshd
          port     = ssh
          logpath  = %(sshd_log)s
          backend  = %(sshd_backend)s
        '';
      }
      // lib.optionalAttrs cfg.enableCaddyJail {
        # Protection Caddy contre les rafales 429 (rate-limit) et scanners de vulnérabilités
        caddy-abuse = ''
          enabled  = true
          filter   = caddy-abuse
          port     = http,https
          logpath  = ${config.services.caddy.logDir}/access-*.log
          backend  = auto
          maxretry = 15
          findtime = 2m
          bantime  = 2h
        '';
      };
    };

    systemd.tmpfiles.rules = lib.mkIf cfg.enableCaddyJail [
      "f ${config.services.caddy.logDir}/access-init.log 0640 ${config.services.caddy.user} ${config.services.caddy.group} -"
    ];

    systemd.services.fail2ban = lib.mkIf cfg.enableCaddyJail {
      after = [ "caddy.service" ];
      wants = [ "caddy.service" ];
    };

    # Collecte des métriques KPI/KRI via Textfile Collector
    systemd.services.fail2ban-metrics-collector = {
      description = "Collect Fail2ban metrics for Prometheus";
      after = [ "fail2ban.service" ];
      path = with pkgs; [
        fail2ban
        gawk
        coreutils
        sqlite
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        ExecStart = pkgs.writeShellScript "collect-f2b-metrics" ''
          set -euo pipefail
          METRICS_DIR="/var/lib/prometheus-node-exporter-textfiles"
          mkdir -p "$METRICS_DIR"
          DB_PATH="/var/lib/fail2ban/fail2ban.sqlite3"
          TMP_FILE="$METRICS_DIR/fail2ban.prom.$$.tmp"

          {
            echo "# HELP fail2ban_banned_current Number of currently banned IPs"
            echo "# TYPE fail2ban_banned_current gauge"
            for jail in ${lib.concatStringsSep " " monitoredJails}; do
              BANNED_NOW=$(fail2ban-client status "$jail" 2>/dev/null | grep "Currently banned" | awk -F: '{ print $2 }' | tr -d '[:space:]' || echo "0")
              echo "fail2ban_banned_current{jail=\"$jail\"} ''${BANNED_NOW:-0}"
            done

            echo ""
            echo "# HELP fail2ban_failed_total Total number of failed attempts"
            echo "# TYPE fail2ban_failed_total counter"
            for jail in ${lib.concatStringsSep " " monitoredJails}; do
              FAILED_TOTAL=$(fail2ban-client status "$jail" 2>/dev/null | grep "Total failed" | awk -F: '{ print $2 }' | tr -d '[:space:]' || echo "0")
              echo "fail2ban_failed_total{jail=\"$jail\"} ''${FAILED_TOTAL:-0}"
            done

            echo ""
            echo "# HELP fail2ban_banned_history_total Total number of bans in history"
            echo "# TYPE fail2ban_banned_history_total counter"
            echo "# HELP fail2ban_repeat_offenders_total Number of unique IPs banned more than once"
            echo "# TYPE fail2ban_repeat_offenders_total gauge"
            echo "# HELP fail2ban_attack_velocity_1h Number of bans in the last hour"
            echo "# TYPE fail2ban_attack_velocity_1h gauge"
            echo "# HELP fail2ban_botnet_density_ratio Ratio of unique IPs over total bans"
            echo "# TYPE fail2ban_botnet_density_ratio gauge"
            echo "# HELP fail2ban_persistence_score_total Number of IPs banned more than 3 times"
            echo "# TYPE fail2ban_persistence_score_total gauge"

            for jail in ${lib.concatStringsSep " " monitoredJails}; do
              BANNED_HISTORY=0
              REPEAT_OFFENDERS=0
              VELOCITY_1H=0
              BOTNET_RATIO=0
              PERSISTENCE_SCORE=0

              if [ -f "$DB_PATH" ]; then
                BANNED_HISTORY=$(sqlite3 "$DB_PATH" "SELECT count(*) FROM bans WHERE jail = '$jail';" || echo "0")
                REPEAT_OFFENDERS=$(sqlite3 "$DB_PATH" "SELECT count(*) FROM (SELECT ip FROM bans WHERE jail = '$jail' GROUP BY ip HAVING count(ip) > 1);" || echo "0")
                VELOCITY_1H=$(sqlite3 "$DB_PATH" "SELECT count(*) FROM bans WHERE jail = '$jail' AND timeofban > strftime('%s', 'now') - 3600;" || echo "0")
                BOTNET_RATIO=$(sqlite3 "$DB_PATH" "SELECT CASE WHEN count(*) > 0 THEN CAST(count(DISTINCT ip) AS FLOAT) / count(*) ELSE 0 END FROM bans WHERE jail = '$jail';" || echo "0")
                PERSISTENCE_SCORE=$(sqlite3 "$DB_PATH" "SELECT count(*) FROM bans WHERE jail = '$jail' AND bancount > 3;" || echo "0")
              fi

              echo "fail2ban_banned_history_total{jail=\"$jail\"} ''${BANNED_HISTORY:-0}"
              echo "fail2ban_repeat_offenders_total{jail=\"$jail\"} ''${REPEAT_OFFENDERS:-0}"
              echo "fail2ban_attack_velocity_1h{jail=\"$jail\"} ''${VELOCITY_1H:-0}"
              echo "fail2ban_botnet_density_ratio{jail=\"$jail\"} ''${BOTNET_RATIO:-0}"
              echo "fail2ban_persistence_score_total{jail=\"$jail\"} ''${PERSISTENCE_SCORE:-0}"
            done
          } > "$TMP_FILE"

          mv "$TMP_FILE" "$METRICS_DIR/fail2ban.prom"
        '';
      };
    };

    systemd.timers.fail2ban-metrics-collector = {
      description = "Run Fail2ban metrics collector every minute";
      timerConfig = {
        OnBootSec = "1m";
        OnUnitActiveSec = "1m";
      };
      wantedBy = [ "timers.target" ];
    };
  };
}
