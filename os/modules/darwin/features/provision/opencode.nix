{
  lib,
  config,
  ...
}:
let
  cfg = config.my.features.ai.opencode;
in
{
  options.my.features.ai.opencode = {
    enable = lib.mkEnableOption "OpenCode AI coding agent (via Homebrew)";
  };

  config = lib.mkIf cfg.enable {
    homebrew.enable = true;

    homebrew.brews = [
      "opencode"
    ];
  };
}
