{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.my.features.ai.agent-skills;

  # Fonction helper pour générer les fichiers home.file pour une source donnée
  mkSkillEntries =
    {
      sourceRoot,
      subDir ? "skills",
      targets ? [ ],
    }:
    let
      skillsPath = if subDir != "" then "${sourceRoot}/${subDir}" else "${sourceRoot}";
      allSkills =
        if builtins.pathExists skillsPath then
          builtins.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir skillsPath))
        else
          [ ];
      selectedSkills = if targets == [ ] then allSkills else lib.intersectLists targets allSkills;
    in
    lib.listToAttrs (
      lib.concatMap (
        targetDir:
        map (skillName: {
          name = "${targetDir}/${skillName}";
          value = {
            source = "${skillsPath}/${skillName}";
            recursive = true;
          };
        }) selectedSkills
      ) cfg.targetDirs
    );

  # Entrées pour Anthropic
  anthropicEntries =
    if cfg.sources.anthropic.enable && (inputs ? anthropic-agent-skills) then
      mkSkillEntries {
        sourceRoot = inputs.anthropic-agent-skills;
        subDir = "skills";
        targets = cfg.sources.anthropic.targets;
      }
    else
      { };

  # Entrées pour Matt Pocock (organisées par catégories sous skills/<category>/)
  mattpocockEntries =
    if cfg.sources.mattpocock.enable && (inputs ? mattpocock-agent-skills) then
      lib.foldl' (
        acc: category:
        acc
        // (mkSkillEntries {
          sourceRoot = inputs.mattpocock-agent-skills;
          subDir = "skills/${category}";
          targets = cfg.sources.mattpocock.targets;
        })
      ) { } cfg.sources.mattpocock.categories
    else
      { };

  # Entrées pour Superpowers (obra/superpowers)
  superpowersEntries =
    if cfg.sources.superpowers.enable && (inputs ? superpowers-agent-skills) then
      mkSkillEntries {
        sourceRoot = inputs.superpowers-agent-skills;
        subDir = "skills";
        targets = cfg.sources.superpowers.targets;
      }
    else
      { };

  # Entrées pour les sources additionnelles futures
  customEntries = lib.concatMapAttrs (
    _: srcCfg:
    if srcCfg.enable then
      mkSkillEntries {
        sourceRoot = srcCfg.src;
        inherit (srcCfg) subDir;
        inherit (srcCfg) targets;
      }
    else
      { }
  ) cfg.customSources;

in
{
  options.my.features.ai.agent-skills = {
    enable = lib.mkEnableOption "Gestion reproductible et déclarative des Agent Skills (AGY, OpenCode)";

    targetDirs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        ".gemini/config/skills"
        ".config/opencode/skills"
      ];
      description = "Répertoires cibles (relatifs au HOME) où projeter les skills (AGY, OpenCode, etc.).";
    };

    enableNodejs = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Inclure Node.js dans l'environnement pour le runtime des scripts de skills et npx skills.";
    };

    sources = {
      anthropic = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Activer les skills du dépôt anthropics/skills.";
        };
        targets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Liste des skills à importer (vide pour tous les skills du dépôt).";
        };
      };

      mattpocock = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Activer les skills du dépôt mattpocock/skills.";
        };
        categories = lib.mkOption {
          type = lib.types.listOf (
            lib.types.enum [
              "engineering"
              "productivity"
              "in-progress"
              "misc"
            ]
          );
          default = [
            "engineering"
            "productivity"
          ];
          description = "Catégories de skills à importer depuis mattpocock/skills.";
        };
        targets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Liste des skills à importer (vide pour tous les skills des catégories sélectionnées).";
        };
      };

      superpowers = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Activer les skills du dépôt obra/superpowers.";
        };
        targets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Liste des skills à importer (vide pour tous les skills du dépôt).";
        };
      };
    };

    customSources = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            enable = lib.mkEnableOption "Activer cette source de skills";
            src = lib.mkOption {
              type = lib.types.path;
              description = "Chemin ou flake input de la source";
            };
            subDir = lib.mkOption {
              type = lib.types.str;
              default = "skills";
              description = "Sous-dossier contenant les skills dans la source";
            };
            targets = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Liste de skills spécifiques (vide pour tous)";
            };
          };
        }
      );
      default = { };
      description = "Dépôts ou dossiers additionnels d'Agent Skills";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = lib.optionals cfg.enableNodejs [
      pkgs.nodejs_22
    ];

    # Projection immuable dans les répertoires cibles (~/.gemini/config/skills/, ~/.config/opencode/skills/, ...)
    home.file = anthropicEntries // mattpocockEntries // superpowersEntries // customEntries;
  };
}
