{
  lib,
  config,
  ...
}:
let
  cfg = config.my.features.ai.antigravity;
in
{
  options.my.features.ai.antigravity = {
    app.enable = lib.mkEnableOption "Google Antigravity 2.0 desktop app (via Homebrew Cask)";
    ide.enable = lib.mkEnableOption "Google Antigravity IDE legacy app (via Homebrew Cask)";
  };

  config = lib.mkIf (cfg.app.enable || cfg.ide.enable) {
    homebrew.enable = true;

    homebrew.casks =
      lib.optional cfg.app.enable "antigravity" ++ lib.optional cfg.ide.enable "antigravity-ide";

    my.registry.dockApps = lib.optional cfg.app.enable "/Applications/Antigravity.app";
  };
}
