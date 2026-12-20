{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.my.features.ai.antigravity;
  inherit (pkgs.stdenv.hostPlatform) system isDarwin isLinux;
  agPkgs = inputs.antigravity-nix.packages.${system};

  cliPkg = cfg.cli.package;

  mkGuiOverrideArgs =
    isIde:
    lib.optionalAttrs (cfg.srcOverride != null) {
      inherit (cfg) srcOverride;
    }
    // lib.optionalAttrs isLinux (
      {
        useFHS = cfg.variant == "fhs";
        inherit (cfg.browser) useUserProfile;
        inherit (cfg) extraBwrapArgs;
      }
      // lib.optionalAttrs (cfg.browser.package != null) {
        browserPkg = cfg.browser.package;
      }
      // lib.optionalAttrs (cfg.browser.profileDir != null) {
        browserProfileDir = cfg.browser.profileDir;
      }
      // lib.optionalAttrs (isIde && cfg.variant == "no-fhs") {
        google-antigravity-cli = cliPkg;
      }
    );

  baseAppPkg =
    let
      raw =
        if isLinux && cfg.variant == "no-fhs" then
          agPkgs.google-antigravity-no-fhs
        else
          agPkgs.google-antigravity;
      args = mkGuiOverrideArgs false;
    in
    if args == { } then raw else raw.override args;

  idePkg =
    let
      raw =
        if isLinux && cfg.variant == "no-fhs" then
          agPkgs.google-antigravity-ide-no-fhs
        else
          agPkgs.google-antigravity-ide;
      args = mkGuiOverrideArgs true;
    in
    if args == { } then raw else raw.override args;

  settingsPatchFile = pkgs.writeText "agy-settings-patch.json" (builtins.toJSON cfg.settings);

  # Fusion non destructive : préserve les réglages interactifs d'agy
  # (model, colorScheme, trustedWorkspaces, permissions projet) et droits 0600.
  mergeSettingsScript = ''
    settings_file="$HOME/.gemini/antigravity-cli/settings.json"
    settings_dir="$(dirname "$settings_file")"
    mkdir -p "$settings_dir"
    if [ -L "$settings_file" ]; then
      echo "agy-merge: $settings_file est un lien symbolique (ignoré pour préserver la gestion externe)" >&2
    else
      if [ ! -f "$settings_file" ]; then
        (umask 077 && printf '{}\n' > "$settings_file")
      fi
      tmp="$(mktemp "$settings_dir/.settings.json.XXXXXX")"
      if ${lib.getExe pkgs.jq} -s '
        def uniq_add(a; b): ((a // []) + (b // [])) | unique;
        .[0] as $cur | .[1] as $patch |
        ($cur * ($patch | del(.permissions)))
        | if ($patch.permissions? | type) == "object" then
            reduce ["allow", "deny", "ask"][] as $k (.;
              if ($patch.permissions | has($k)) then
                .permissions[$k] = uniq_add($cur.permissions[$k]; $patch.permissions[$k])
              else
                .
              end
            )
          else
            .
          end
      ' "$settings_file" "${settingsPatchFile}" > "$tmp"; then
        chmod 600 "$tmp"
        mv "$tmp" "$settings_file"
      else
        rm -f "$tmp"
        echo "agy-merge: échec de fusion JSON dans $settings_file (fichier d'origine conservé)" >&2
      fi
    fi
  '';
in
{
  options.my.features.ai.antigravity = {
    enable = lib.mkEnableOption "Écosystème Google Antigravity (CLI agy, App 2.0, IDE)";

    variant = lib.mkOption {
      type = lib.types.enum [
        "fhs"
        "no-fhs"
      ];
      default = "no-fhs";
      description = "Stratégie de packaging Linux (fhs via bubblewrap ou no-fhs via autoPatchelfHook avec backend agy.unwrapped).";
    };

    cli = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Installer la CLI agy via jacopone/antigravity-nix.";
      };
      package = lib.mkOption {
        type = lib.types.package;
        default = agPkgs.google-antigravity-cli;
        description = "Paquet google-antigravity-cli à installer.";
      };
    };

    app = {
      enable = lib.mkEnableOption "Antigravity 2.0 (orchestration d'agents)";
    };

    ide = {
      enable = lib.mkEnableOption "Antigravity IDE (legacy, basé sur VS Code)";
    };

    darwinBackend = lib.mkOption {
      type = lib.types.enum [
        "nix"
        "homebrew"
      ];
      default = "homebrew";
      description = "Source des applications GUI sur macOS (homebrew = casks officiels signés Apple, nix = paquets expérimentaux antigravity-nix).";
    };

    browser = {
      package = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Override browserPkg sur Linux pour /browser (ex: pkgs.chromium, pkgs.brave).";
      };
      profileDir = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Override browserProfileDir sur Linux si browserPkg n'a pas de défaut connu.";
      };
      useUserProfile = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Réutiliser le profil navigateur utilisateur (false pour isoler).";
      };
    };

    extraBwrapArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Arguments bubblewrap supplémentaires pour la variante FHS (Linux).";
    };

    srcOverride = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Tarball ou DMG local de secours si le CDN upstream est inaccessible.";
    };

    manageSettings = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Fusionner de manière non destructive cfg.settings dans ~/.gemini/antigravity-cli/settings.json.";
    };

    settings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Fragment JSON fusionné dans settings.json (permissions.allow/deny/ask en union dédupliquée).";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      lib.optional cfg.cli.enable cliPkg
      ++ lib.optional (cfg.app.enable && (!isDarwin || cfg.darwinBackend == "nix")) baseAppPkg
      ++ lib.optional (cfg.ide.enable && (!isDarwin || cfg.darwinBackend == "nix")) idePkg;

    home.activation.antigravityMergeSettings = lib.mkIf (cfg.manageSettings && cfg.settings != { }) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] mergeSettingsScript
    );
  };
}
