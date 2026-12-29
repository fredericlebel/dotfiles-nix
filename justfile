set shell := ["bash", "-uc"]

# Variables
flake_path     := "."
user           := "flebel"
tailnet_domain := "taila562f9.ts.net"
db_host        := "ecaz." + tailnet_domain
green          := if env_var_or_default("NO_COLOR", "") == "" { GREEN } else { "" }
reset          := if env_var_or_default("NO_COLOR", "") == "" { NORMAL } else { "" }

[private]
default:
    @just --list

# DAY 0 : PROVISIONING & BOOTSTRAP (Le socle)

# [Day 0] Installer Determinate Nix (méthode officielle)
[group('day-0')]
[group('nix')]
install-nix:
    @echo "{{green}}❄️  Day 0 (Nix): Installation de Determinate Nix...{{reset}}"
    curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install

# [Day 0] Mettre à jour Determinate Nix
[group('day-0')]
[group('nix')]
update-nix:
    @echo "{{green}}🔄 Day 0 (Nix): Vérification de la mise à jour...{{reset}}"
    @if command -v determinate-nixd > /dev/null; then \
        sudo determinate-nixd upgrade; \
    else \
        echo "determinate-nixd non trouvé. Utilisation de la méthode de réinstallation..."; \
        curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install; \
    fi

# [Day 0] Vérifier l'état de l'installation et les versions
[group('day-0')]
[group('nix')]
status-nix:
    @echo "{{green}}📊 Day 0 (Nix): État du système...{{reset}}"
    @echo "--- Version de Nix ---"
    nix --version
    @echo "--- État de Determinate Nix ---"
    @if command -v determinate-nixd > /dev/null; then \
        determinate-nixd --help | head -n 1; \
        echo "Le service est opérationnel."; \
    else \
        echo "determinate-nixd n'est pas installé ou pas dans le PATH."; \
    fi

# [Day 0] Setup initial du Mac
[group('day-0')]
[group('macos')]
[macos]
setup-mac:
    @echo "{{green}}🍎 Day 0 (Setup): Installation des outils de base sur Mac...{{reset}}"
    xcode-select --install || true
    command -v brew >/dev/null || /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    command -v nix >/dev/null || just install-nix

# [Day 0] Installation NixOS "from scratch" via nixos-anywhere
[group('day-0')]
install-server host ip:
    @echo "{{green}}💿 Day 0 (Install): Déploiement NixOS sur métal nu ({{host}})...{{reset}}"
    git add -N os/ flake.nix flake.lock
    nix run github:nix-community/nixos-anywhere -- --build-on remote --flake .#{{host}} root@{{ip}}

# DAY 1 : INITIALISATION & CODE (Le premier lancement)

# [Day 1] Formater tout le projet
[group('day-1')]
fmt:
    @echo "{{green}}🎨 Day 1 (Format): Nettoyage du code...{{reset}}"
    nix fmt

# [Day 1] Vérifier la configuration avant le premier push (évaluation rapide)
[group('day-1')]
check:
    @echo "{{green}}🔍 Day 1 (Check): Évaluation des configurations (NixOS, Darwin, Colmena)...{{reset}}"
    @nix eval --json .#nixosConfigurations --apply 'builtins.mapAttrs (_: c: c.config.system.build.toplevel.drvPath)' > /dev/null
    @nix eval --json .#darwinConfigurations --apply 'builtins.mapAttrs (_: c: c.system.drvPath)' > /dev/null
    @nix eval --json .#colmenaHive.toplevel --apply 'builtins.mapAttrs (_: d: d.drvPath)' > /dev/null
    @echo "{{green}}✅ Toutes les configurations sont valides !{{reset}}"

# [Day 1] Vérifier un hôte spécifique
[group('day-1')]
check-host host:
    @echo "{{green}}🔍 Day 1 (Check): Évaluation de {{host}}...{{reset}}"
    @if nix eval .#nixosConfigurations.{{host}}.config.system.build.toplevel.drvPath > /dev/null 2>&1; then \
        echo "{{green}}✅ NixOS ({{host}}) est valide !{{reset}}"; \
    elif nix eval .#darwinConfigurations.{{host}}.system.drvPath > /dev/null 2>&1; then \
        echo "{{green}}✅ Darwin ({{host}}) est valide !{{reset}}"; \
    else \
        echo "❌ Hôte {{host}} introuvable ou erreur d'évaluation"; \
        exit 1; \
    fi

# [Day 1] Vérification approfondie du Flake (avec build complet des checks)
[group('day-1')]
check-all:
    @echo "{{green}}🔍 Day 1 (Check): Vérification complète du Flake...{{reset}}"
    nix flake check --show-trace

# DAY 2 : DEPLOY & COLMENA (Le "Run" quotidien)

# [Day 2] Mettre à jour le Mac local (nix-darwin)
[group('day-2')]
[group('darwin')]
[macos]
switch-mac host=`hostname -s`:
    @echo "{{green}}🍏 Day 2 (Deploy): Mise à jour de {{host}}...{{reset}}"
    git add -N os/ flake.nix flake.lock
    nom build .#darwinConfigurations.{{host}}.system
    sudo ./result/sw/bin/darwin-rebuild switch --flake .#{{host}}

# [Day 2] Déployer sur les serveurs Linux ciblés via Colmena
[group('day-2')]
[group('colmena')]
deploy +TARGETS:
    @echo "{{green}}☁️  Day 2 (Deploy): Colmena apply sur {{ TARGETS }}...{{reset}}"
    git add -N os/ flake.nix flake.lock
    colmena apply --verbose --on {{ TARGETS }} --build-on-target switch

# [Day 2] Déployer sur tous les serveurs Linux définis dans l'inventaire via Colmena
[group('day-2')]
[group('colmena')]
deploy-all:
    @echo "{{green}}☁️  Day 2 (Deploy): Colmena apply sur ...{{reset}}"
    git add -N os/ flake.nix flake.lock
    colmena apply --verbose --build-on-target switch

# [Day 2] Déployer sur les serveurs Linux ciblés avec reboot via Colmena
[group('day-2')]
[group('colmena')]
deploy-reboot +TARGETS:
    @echo "{{green}}☁️  Day 2 (Deploy): Colmena apply + reboot sur {{ TARGETS }}...{{reset}}"
    git add -N os/ flake.nix flake.lock
    colmena apply --verbose --on {{ TARGETS }} --build-on-target --reboot

# DAY 2 : SECRETS (Gestion SOPS)

# [Day 2] Éditer les secrets d'un hôte
[group('day-2')]
[group('secrets')]
edit-secret host:
    sops os/secrets/{{host}}.yaml

# [Day 2] Rotation des clés (re-chiffrage complet)
[group('day-2')]
[group('secrets')]
rotate-secrets:
    @echo "{{green}}🔄 Day 2 (Secrets): Rotation SOPS...{{reset}}"
    find os/secrets/ -name "*.yaml" -exec sops updatekeys -y {} \;

# DAY 2 : OPS & MAINTENANCE

# [Day 2] Nettoyage profond des profils Nix
[group('day-2')]
[group('ops')]
clean age='7d':
    @echo "{{green}}🧹 Day 2 (Ops): Nettoyage des générations > {{age}}...{{reset}}"
    {{ if os() == "macos" { "nix-collect-garbage -d" } else { "sudo nix-env -p /nix/var/nix/profiles/system --delete-generations " + age + " && nix-collect-garbage -d" } }}
    nix store optimise

# [Day 2] Voir les logs d'un service systemd distant
[group('day-2')]
[group('ops')]
logs host service:
    @echo "{{green}}📋 Day 2 (Ops): Logs de {{service}} sur {{host}}...{{reset}}"
    ssh {{user}}@{{host}}.opval.com "sudo journalctl -u {{service}} -f"

# [Day 2] Mettre à jour une dépendance du Flake
[group('day-2')]
[group('ops')]
update-input input:
    @echo "{{green}}📦 Day 2 (Ops): Update de {{input}}...{{reset}}"
    nix flake lock --update-input {{input}}

# DAY 2 : OPENTOFU / INFRASTRUCTURE AS CODE

# Recette privée : Centralisation et injection Just-In-Time des secrets SOPS pour OpenTofu
[private]
with-secrets *cmd:
    @export PG_CONN_STR="postgres://opentofu:$(sops -d --extract '["postgres-opentofu-password"]' os/secrets/ecaz.yaml)@{{db_host}}:5432/opentofu?sslmode=require" && \
     export GITHUB_TOKEN="$(sops -d --extract '["github-token"]' os/secrets/github.yaml)" && \
     export TAILSCALE_OAUTH_CLIENT_ID="$(sops -d --extract '["tailscale-oauth-client-id"]' os/secrets/tailscale.yaml)" && \
     export TAILSCALE_OAUTH_CLIENT_SECRET="$(sops -d --extract '["tailscale-oauth-client-secret"]' os/secrets/tailscale.yaml)" && \
     export TF_VAR_discord_webhook_url="$(sops -d --extract '["tailscale-discord-webhook-url"]' os/secrets/tailscale.yaml)" && \
     export TF_VAR_tailscale_contact_email="$(sops -d --extract '["tailscale-contact-email"]' os/secrets/tailscale.yaml)" && \
     export POCKETID_API_TOKEN="$(sops -d --extract '["pocket-id-api-key"]' os/secrets/ecaz.yaml)" && \
     {{cmd}}

# [Day 2] OpenTofu: Initialiser un niveau d'infrastructure
[group('day-2')]
[group('tofu')]
tofu-init layer='01-core-network':
    @echo "{{green}}🧅 OpenTofu: Initialisation (niveau: {{layer}})...{{reset}}"
    @just with-secrets tofu -chdir=infrastructure/{{layer}} init

# [Day 2] OpenTofu: Prévisualiser les changements (plan)
[group('day-2')]
[group('tofu')]
tofu-plan layer='01-core-network':
    @echo "{{green}}🧅 OpenTofu: Planification (niveau: {{layer}})...{{reset}}"
    @just with-secrets tofu -chdir=infrastructure/{{layer}} plan

# [Day 2] OpenTofu: Appliquer les changements (apply)
[group('day-2')]
[group('tofu')]
tofu-apply layer='01-core-network' args='-lock=false':
    @echo "{{green}}🧅 OpenTofu: Application des changements (niveau: {{layer}})...{{reset}}"
    @just with-secrets tofu -chdir=infrastructure/{{layer}} apply {{args}}

# [Day 2] OpenTofu: Déverrouiller un verrou d'état
[group('day-2')]
[group('tofu')]
tofu-unlock lock_id layer='01-core-network':
    @echo "{{green}}🧅 OpenTofu: Déverrouillage d'état (niveau: {{layer}})...{{reset}}"
    @just with-secrets tofu -chdir=infrastructure/{{layer}} force-unlock {{lock_id}}

# [Day 2] OpenTofu: Formater tout le code HCL
[group('day-2')]
[group('tofu')]
tofu-fmt:
    @echo "{{green}}🧅 OpenTofu: Formatage du code HCL...{{reset}}"
    tofu fmt -recursive infrastructure/

# [Day 2] OpenTofu: Valider la configuration d'un niveau
[group('day-2')]
[group('tofu')]
tofu-validate layer='01-core-network':
    @echo "{{green}}🧅 OpenTofu: Validation (niveau: {{layer}})...{{reset}}"
    @just with-secrets tofu -chdir=infrastructure/{{layer}} validate

# [Day 2] OpenTofu: Lire un output d'un niveau (ex: just tofu-output 04-services forgejo_client_id)
[group('day-2')]
[group('tofu')]
tofu-output layer='04-services' *args:
    @just with-secrets tofu -chdir=infrastructure/{{layer}} output {{args}}

# DAY 2 : RESTIC & BACKUPS (Sauvegardes S3)

# [Day 2] Restic: Lister tous les hôtes ayant des sauvegardes dans le bucket S3 (Niveau 1)
[group('day-2')]
[group('restic')]
restic-hosts auth_host='ecaz':
    @echo "{{green}}🔍 Restic: Hôtes enregistrés dans le bucket S3 (Niveau 1)...{{reset}}"
    @export $(sops -d --extract '["restic-postgres-env"]' os/secrets/{{auth_host}}.yaml | xargs) && \
     nix run nixpkgs#rclone -- lsf --s3-provider Other --s3-access-key-id "$AWS_ACCESS_KEY_ID" --s3-secret-access-key "$AWS_SECRET_ACCESS_KEY" --s3-endpoint "s3.us-west-000.backblazeb2.com" :s3:backups-opval-com/

# [Day 2] Restic: Lister tous les services/dépôts de sauvegardes d'un hôte (Niveau 2)
[group('day-2')]
[group('restic')]
restic-services host='ecaz' auth_host='ecaz':
    @echo "{{green}}🔍 Restic: Services sauvegardés pour {{host}} (Niveau 2)...{{reset}}"
    @export $(sops -d --extract '["restic-postgres-env"]' os/secrets/{{auth_host}}.yaml | xargs) && \
     nix run nixpkgs#rclone -- lsf --s3-provider Other --s3-access-key-id "$AWS_ACCESS_KEY_ID" --s3-secret-access-key "$AWS_SECRET_ACCESS_KEY" --s3-endpoint "s3.us-west-000.backblazeb2.com" :s3:backups-opval-com/{{host}}/

# [Day 2] Restic: Lister les snapshots d'un hôte et service (ex: just restic-snapshots ecaz)
[group('day-2')]
[group('restic')]
restic-snapshots host service='postgres':
    @echo "{{green}}📦 Restic: Snapshots pour {{host}} (service: {{service}})...{{reset}}"
    @export $(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-env"]' os/secrets/{{host}}.yaml | xargs) && \
     export RESTIC_PASSWORD=$(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-password"]' os/secrets/{{host}}.yaml) && \
     export RESTIC_REPOSITORY="s3:s3.us-west-000.backblazeb2.com/backups-opval-com/{{host}}/{{ if service == "postgres" { "postgresql" } else { service } }}" && \
     restic snapshots

# [Day 2] Restic: Vérifier l'intégrité d’un dépôt S3
[group('day-2')]
[group('restic')]
restic-check host service='postgres':
    @echo "{{green}}🔍 Restic: Vérification d'intégrité pour {{host}} (service: {{service}})...{{reset}}"
    @export $(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-env"]' os/secrets/{{host}}.yaml | xargs) && \
     export RESTIC_PASSWORD=$(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-password"]' os/secrets/{{host}}.yaml) && \
     export RESTIC_REPOSITORY="s3:s3.us-west-000.backblazeb2.com/backups-opval-com/{{host}}/{{ if service == "postgres" { "postgresql" } else { service } }}" && \
     restic check

# [Day 2] Restic: Lister le contenu d'un snapshot
[group('day-2')]
[group('restic')]
restic-ls host service='postgres' snapshot='latest':
    @echo "{{green}}📂 Restic: Contenu du snapshot {{snapshot}} pour {{host}} ({{service}})...{{reset}}"
    @export $(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-env"]' os/secrets/{{host}}.yaml | xargs) && \
     export RESTIC_PASSWORD=$(sops -d --extract '["restic-{{ if service == "postgresql" { "postgres" } else { service } }}-password"]' os/secrets/{{host}}.yaml) && \
     export RESTIC_REPOSITORY="s3:s3.us-west-000.backblazeb2.com/backups-opval-com/{{host}}/{{ if service == "postgres" { "postgresql" } else { service } }}" && \
     restic ls {{snapshot}}

# DAY 2 : AGENT SKILLS (AGY & Écosystème IA)

# [Day 2] Lister les Agent Skills installés et actifs (AGY & OpenCode)
[group('day-2')]
[group('agent-skills')]
agent-skills-list:
    @echo "{{green}}🧩 Plugins AGY dans $HOME/.gemini/config/plugins :{{reset}}"
    @if command -v agy >/dev/null 2>&1; then \
        agy plugin list; \
    elif [ -d "$HOME/.gemini/config/plugins" ]; then \
        ls -l "$HOME/.gemini/config/plugins"; \
    else \
        echo "Aucun plugin AGY installé pour le moment."; \
    fi
    @echo "{{green}}🧠 Agent Skills OpenCode dans $HOME/.config/opencode/skills :{{reset}}"
    @if [ -d "$HOME/.config/opencode/skills" ]; then \
        ls -l "$HOME/.config/opencode/skills"; \
    else \
        echo "Aucun skill OpenCode installé pour le moment."; \
    fi

# [Day 2] Mettre à jour l'input Flake des skills d'Anthropic (sans appliquer automatiquement)
[group('day-2')]
[group('agent-skills')]
agent-skills-update-anthropic:
    @echo "{{green}}🔄 Mise à jour de l'input Flake anthropic-agent-skills...{{reset}}"
    nix flake lock --update-input anthropic-agent-skills
    @if command -v jq >/dev/null 2>&1; then \
        echo "Nouvelle révision : $(jq -r '.nodes["anthropic-agent-skills"].locked.rev[0:8]' flake.lock)"; \
    fi
    @echo "{{green}}✅ flake.lock mis à jour. Exécutez 'just switch-mac' (après PR/merge ou test sur branche) pour appliquer.{{reset}}"

# [Day 2] Mettre à jour l'input Flake des skills de Matt Pocock (sans appliquer automatiquement)
[group('day-2')]
[group('agent-skills')]
agent-skills-update-mattpocock:
    @echo "{{green}}🔄 Mise à jour de l'input Flake mattpocock-agent-skills...{{reset}}"
    nix flake lock --update-input mattpocock-agent-skills
    @if command -v jq >/dev/null 2>&1; then \
        echo "Nouvelle révision : $(jq -r '.nodes["mattpocock-agent-skills"].locked.rev[0:8]' flake.lock)"; \
    fi
    @echo "{{green}}✅ flake.lock mis à jour. Exécutez 'just switch-mac' (après PR/merge ou test sur branche) pour appliquer.{{reset}}"

# [Day 2] Mettre à jour l'input Flake des skills Superpowers (obra/superpowers, sans appliquer automatiquement)
[group('day-2')]
[group('agent-skills')]
agent-skills-update-superpowers:
    @echo "{{green}}🔄 Mise à jour de l'input Flake superpowers-agent-skills...{{reset}}"
    nix flake lock --update-input superpowers-agent-skills
    @if command -v jq >/dev/null 2>&1; then \
        echo "Nouvelle révision : $(jq -r '.nodes["superpowers-agent-skills"].locked.rev[0:8]' flake.lock)"; \
    fi
    @echo "{{green}}✅ flake.lock mis à jour. Exécutez 'just switch-mac' (après PR/merge ou test sur branche) pour appliquer.{{reset}}"

# [Day 2] Rechercher des skills dans le catalogue communautaire skills.sh
[group('day-2')]
[group('agent-skills')]
agent-skills-find query="":
    npx skills find {{query}}

# DAY 2 : ANTIGRAVITY (CLI agy & App 2.0)

# [Day 2] Afficher l'état et les versions d'Antigravity (CLI, lockfile, app, plugins)
[group('day-2')]
[group('antigravity')]
agy-status:
    @echo "{{green}}🛰️  Antigravity: État de l'installation...{{reset}}"
    @if command -v agy >/dev/null 2>&1; then \
        echo "CLI installée : $(command -v agy) (v$(agy --version))"; \
    else \
        echo "CLI installée : absente"; \
    fi
    @if [ -f flake.lock ] && command -v jq >/dev/null 2>&1; then \
        echo "Input flake.lock : $(jq -r '.nodes["antigravity-nix"].locked | "\(.owner)/\(.repo)@\(.rev[0:8])"' flake.lock)"; \
    fi
    @for app in "/Applications/Antigravity.app" "/Applications/Antigravity IDE.app"; do \
        if [ -d "$app" ]; then \
            echo "App présente : $app"; \
        else \
            echo "App absente  : $app"; \
        fi; \
    done
    @if [ -d "$HOME/.gemini/config/plugins" ]; then \
        echo "Plugins AGY  : $(ls -1 "$HOME/.gemini/config/plugins" | wc -l | tr -d ' ') ($(ls -1 "$HOME/.gemini/config/plugins" | tr '\n' ' '))"; \
    else \
        echo "Plugins AGY  : 0"; \
    fi

# [Day 2] Mettre à jour l'input Flake antigravity-nix (sans appliquer automatiquement)
[group('day-2')]
[group('antigravity')]
agy-update:
    @echo "{{green}}🔄 Mise à jour de l'input Flake antigravity-nix...{{reset}}"
    nix flake lock --update-input antigravity-nix
    @if command -v jq >/dev/null 2>&1; then \
        echo "Nouvelle révision : $(jq -r '.nodes["antigravity-nix"].locked.rev[0:8]' flake.lock)"; \
    fi
    @echo "{{green}}✅ flake.lock mis à jour. Exécutez 'just switch-mac' (après PR/merge ou test sur branche) pour appliquer.{{reset}}"

# [Day 2] Diagnostiquer la configuration AGY (JSON, sandbox Nix, symlinks plugins)
[group('day-2')]
[group('antigravity')]
agy-doctor:
    @echo "{{green}}🩺 Antigravity: Diagnostic de la configuration...{{reset}}"
    @settings="$HOME/.gemini/antigravity-cli/settings.json"; \
    if [ ! -e "$settings" ]; then \
        echo "⚠️  settings.json absent ($settings)"; \
    elif [ -L "$settings" ]; then \
        echo "⚠️  settings.json est un symlink -> $(readlink "$settings") (le merge HM et agy-wrapper.sh l'ignoreront)"; \
    elif jq empty "$settings" 2>/dev/null; then \
        echo "✅ settings.json valide ($(stat -c '%a' "$settings" 2>/dev/null || stat -f '%Lp' "$settings"))"; \
        for rule in "read_file(/nix/store)" "read_file(/etc/profiles/per-user/$USER)"; do \
            if jq -e --arg r "$rule" '(.permissions.allow // []) | index($r) != null' "$settings" >/dev/null; then \
                echo "✅ Règle présente : $rule"; \
            else \
                echo "⚠️  Règle manquante : $rule"; \
            fi; \
        done; \
    else \
        echo "❌ settings.json invalide (JSON corrompu)"; \
        exit 1; \
    fi
    @mcp="$HOME/.gemini/config/mcp_config.json"; \
    if [ -f "$mcp" ]; then \
        if jq empty "$mcp" 2>/dev/null; then \
            echo "✅ mcp_config.json valide"; \
        else \
            echo "❌ mcp_config.json invalide"; \
            exit 1; \
        fi; \
    fi
    @if [ -d "$HOME/.gemini/config/plugins" ]; then \
        broken=$(find -L "$HOME/.gemini/config/plugins" -maxdepth 2 -type l 2>/dev/null || true); \
        if [ -n "$broken" ]; then \
            echo "❌ Liens symboliques cassés dans plugins :"; \
            echo "$broken"; \
            exit 1; \
        else \
            echo "✅ Plugins AGY : aucun symlink cassé"; \
        fi; \
    fi

# [Day 2] Nettoyer les branches locales [gone] (après Squash & Merge) et pruner les worktrees
[group('day-2')]
[group('ops')]
git-cleanup dry='false':
    @echo "{{green}}🧹 Day 2 (Ops): Nettoyage des branches locales [gone] et des worktrees...{{reset}}"
    @if ! git fetch --prune; then \
        echo "⚠️  git fetch --prune a échoué (hors ligne ?), poursuite avec l'état local."; \
    fi
    @git worktree prune
    @gone_branches=""; \
    while IFS='|' read -r branch track head wtpath; do \
        if [ "$track" = "[gone]" ] && [ "$branch" != "main" ] && [ "$head" != "*" ] && [ -z "$wtpath" ]; then \
            gone_branches="${gone_branches}${branch}"$'\n'; \
        fi; \
    done < <(LC_ALL=C git for-each-ref --format='%(refname:short)|%(upstream:track)|%(HEAD)|%(worktreepath)' refs/heads); \
    if [ -z "$gone_branches" ]; then \
        echo "✅ Aucune branche locale [gone] à supprimer."; \
    elif [ "{{dry}}" = "true" ]; then \
        echo "🔎 [dry-run] Branches locales [gone] qui seraient supprimées :"; \
        while IFS= read -r b; do \
            if [ -n "$b" ]; then \
                echo "  - $b"; \
            fi; \
        done <<< "$gone_branches"; \
    else \
        while IFS= read -r b; do \
            if [ -n "$b" ]; then \
                git branch -D "$b"; \
            fi; \
        done <<< "$gone_branches"; \
    fi

