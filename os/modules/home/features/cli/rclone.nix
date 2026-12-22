{
  lib,
  config,
  ...
}:
let
  cfg = config.my.features.cli.rclone;
in
{
  options.my.features.cli.rclone = {
    enable = lib.mkEnableOption "rclone pour la synchronisation et le stockage cloud (Google Drive, S3, etc.)";
  };

  config = lib.mkIf cfg.enable {
    programs.rclone.enable = true;
  };
}
