{
  user,
  lib,
  config,
  ...
}:
let
  dockApps = [
    "/System/Applications/System Settings.app"
  ]
  ++ (builtins.filter (x: x != null) config.my.registry.dockApps);

  dockAppsPlist = ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple Computer//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <array>
    ${
      lib.concatMapStrings (app: ''
        	<dict>
        		<key>tile-data</key>
        		<dict>
        			<key>file-data</key>
        			<dict>
        				<key>_CFURLString</key>
        				<string>${lib.escapeXML app}</string>
        				<key>_CFURLStringType</key>
        				<integer>0</integer>
        			</dict>
        		</dict>
        	</dict>
      '') dockApps
    }</array>
    </plist>'';
in
{
  config = {
    system = {
      defaults = {
        NSGlobalDomain.NSWindowResizeTime = 0.001;
        finder = {
          AppleShowAllExtensions = true;
          ShowPathbar = true;
          FXEnableExtensionChangeWarning = false;
        };
        dock = {
          autohide = true;
          autohide-time-modifier = 0.0;
          autohide-delay = 0.0;
          mru-spaces = false;
          # Consommation automatique du registre
          persistent-apps = dockApps;
        };
      };
      stateVersion = 4;

      primaryUser = user;

      # nix-darwin exécute `defaults` (et redémarre le Dock) avant `brew bundle` :
      # si un cask vient d'être installé, le Dock l'a initialisé avec file-mod-date = 0.
      # On réécrit alors persistent-apps après Homebrew et on redémarre le Dock.
      activationScripts.postActivation.text = lib.mkAfter ''
        if [ -z "''${DRY_RUN:-}" ] && launchctl asuser "$(id -u -- ${lib.escapeShellArg user})" sudo --user=${lib.escapeShellArg user} -- defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q '"file-mod-date" = 0;'; then
          echo >&2 "re-applying Dock persistent-apps after Homebrew..."
          launchctl asuser "$(id -u -- ${lib.escapeShellArg user})" sudo --user=${lib.escapeShellArg user} -- defaults write com.apple.dock persistent-apps ${lib.escapeShellArg dockAppsPlist}
          killall -qu ${lib.escapeShellArg user} Dock || true
        fi
      '';
    };

    users.users."${user}" = {
      name = user;
      home = "/Users/${user}";
    };

    security.pam.services.sudo_local.touchIdAuth = true;
  };
}
