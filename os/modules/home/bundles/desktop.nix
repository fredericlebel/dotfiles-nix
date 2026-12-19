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
