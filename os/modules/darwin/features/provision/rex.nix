{
  lib,
  config,
  ...
}:
let
  cfg = config.my.features.terminals.rex;
in
{
  options.my.features.terminals.rex = {
    enable = lib.mkEnableOption "Rex (via Homebrew)";
  };

  config = lib.mkIf cfg.enable {
    homebrew.enable = true;

    homebrew.casks = [
      "rex-app"
    ];

    my.registry.dockApps = [ "/Applications/Rex.app" ];
  };
}
