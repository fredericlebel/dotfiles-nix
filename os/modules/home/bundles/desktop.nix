{
  config,
  lib,
  ...
}:
let
  cfg = config.my.bundles.desktop;
in
{
  imports = [ ];

  options.my.bundles.desktop = {
    enable = lib.mkEnableOption "Bundle d'outils essentiels pour desktop";
  };

  config = lib.mkIf cfg.enable {
    my.features = {
      zsh.enable = true;
      cli = {
        core-utils.enable = true;
        desktop-utils.enable = true;
        htop.enable = true;
        rclone.enable = true;
        screen.enable = true;
        starship.enable = true;
        yazi.enable = true;
      };
      dev = {
        ghq.enable = true;
        git.enable = true;
        gpg.enable = true;
        k9s.enable = true;
      };
      editors = {
        neovim.enable = true;
        vscode = {
          enable = true;
          insiders.enable = true;
        };
      };
      terminals = {
        ghostty.enable = true;
      };
      ai = {
        antigravity = {
          enable = true;
          cli.enable = true;
          app.enable = true;
          ide.enable = false;
          darwinBackend = "homebrew";
          manageSettings = true;
          settings = {
            permissions = {
              allow = [
                "command(git status)"
                "command(git diff)"
                "command(git log)"
                "command(git add)"
                "command(git commit)"
                "command(git branch)"
                "command(git worktree)"
                "command(git rev-parse)"
                "command(git check-ignore)"
                "command(git fetch)"
                "command(gh pr list)"
                "command(gh pr view)"
                "command(just check)"
                "command(just check-all)"
                "command(just check-host)"
                "command(just fmt)"
                "command(just agy-status)"
                "command(just agy-doctor)"
                "command(nix eval)"
                "command(nix flake check)"
                "command(nix fmt)"
                "read_file(/nix/store)"
                "read_file(/nix/var/nix/profiles)"
                "read_file(/run/current-system)"
                "read_file(/etc/profiles/per-user/${config.home.username})"
                "mcp(pacer-mcp_pacer/pacer_pull_data)"
                "mcp(pacer-mcp_pacer/pacer_sync_fitness)"
                "mcp(pacer-mcp_pacer/pacer_query_database)"
                "mcp(pacer-mcp_pacer/pacer_validate_dsl)"
                "mcp(pacer-mcp_pacer/pacer_validate_week)"
                "mcp(pacer-mcp_pacer/pacer_analyze_compliance)"
                "mcp(pacer-mcp_pacer/pacer_get_health)"
              ];
              deny = [
                "read_file(.env)"
                "read_file(.env.*)"
                "read_file(**/.env)"
                "read_file(**/.env.*)"
                "read_file(~/.ssh/**)"
                "read_file(~/.gnupg/**)"
                "read_file(~/.config/sops/**)"
                "read_file(~/.config/gh/**)"
                "read_file(~/.config/rclone/**)"
                "read_file(~/.kube/**)"
                "read_file(~/.gemini/oauth_creds.json)"
                "read_file(~/.gemini/antigravity-cli/antigravity-oauth-token)"
                "command(sops -d)"
                "command(git push --force)"
                "command(git push -f)"
                "command(git push origin main)"
                "command(gh pr merge)"
                "command(tea pr merge)"
                "command(rm -rf /)"
                "command(rm -rf ~)"
              ];
              ask = [
                "command(git push)"
                "command(colmena)"
                "command(just deploy)"
                "command(just deploy-all)"
                "command(just switch-mac)"
                "command(just edit-secret)"
                "command(just rotate-secrets)"
                "command(darwin-rebuild)"
                "read_url(*)"
                "execute_url(*)"
                "mcp(pacer-mcp_pacer/pacer_push_workouts)"
                "mcp(pacer-mcp_pacer/pacer_record_injury)"
                "mcp(pacer-mcp_pacer/pacer_register_race)"
              ];
            };
          };
        };
        agent-skills = {
          enable = true;
          agyPlugins.enable = true;
          sources = {
            anthropic = {
              enable = true;
              targets = [ ]; # Importe l'ensemble des skills disponibles
            };
            mattpocock = {
              enable = false;
              categories = [
                "engineering"
                "productivity"
              ];
              targets = [ ]; # Importe l'ensemble des skills disponibles
            };
            superpowers = {
              enable = true;
              targets = [ ]; # Importe l'ensemble des skills disponibles
            };
          };
        };
      };
    };
  };
}
