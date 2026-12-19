{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.my.features.ai.agent-skills;

  # Normalise les skills d'une source sous forme de liste [{ name; path; }]
  collectSkills =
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
    map (skillName: {
      name = skillName;
      path = "${skillsPath}/${skillName}";
    }) selectedSkills;

  # Spécification unifiée des sources (utilisée pour les plugins AGY et les cibles plates)
  sourcesSpec = {
    anthropic = {
      enable = cfg.sources.anthropic.enable && (inputs ? anthropic-agent-skills);
      skills = collectSkills {
        sourceRoot = inputs.anthropic-agent-skills;
        subDir = "skills";
        inherit (cfg.sources.anthropic) targets;
      };
      manifest = null;
      metadata = {
        name = "anthropic";
        homepage = "https://github.com/anthropics/skills";
        repository = "https://github.com/anthropics/skills";
      };
      extraEntries = [ ];
    };

    mattpocock = {
      enable = cfg.sources.mattpocock.enable && (inputs ? mattpocock-agent-skills);
      skills = lib.concatMap (
        category:
        collectSkills {
          sourceRoot = inputs.mattpocock-agent-skills;
          subDir = "skills/${category}";
          inherit (cfg.sources.mattpocock) targets;
        }
      ) cfg.sources.mattpocock.categories;
      manifest = null;
      metadata = {
        name = "mattpocock";
        homepage = "https://github.com/mattpocock/skills";
        repository = "https://github.com/mattpocock/skills";
      };
      extraEntries = [ ];
    };

    superpowers = {
      enable = cfg.sources.superpowers.enable && (inputs ? superpowers-agent-skills);
      skills = collectSkills {
        sourceRoot = inputs.superpowers-agent-skills;
        subDir = "skills";
        inherit (cfg.sources.superpowers) targets;
      };
      manifest = "${inputs.superpowers-agent-skills}/.antigravity-plugin/plugin.json";
      metadata = {
        name = "superpowers";
      };
      extraEntries = [
        {
          name = "assets/antigravity-logo.png";
          path = "${inputs.superpowers-agent-skills}/assets/antigravity-logo.png";
        }
      ];
    };
  }
  // lib.mapAttrs (name: srcCfg: {
    inherit (srcCfg) enable;
    skills = collectSkills {
      sourceRoot = srcCfg.src;
      inherit (srcCfg) subDir targets;
    };
    manifest = null;
    metadata = {
      inherit name;
    };
    extraEntries = [ ];
  }) cfg.customSources;

  # Projection plate pour les outils attendant skills/<skillName>/ (ex: OpenCode)
  flatSkillEntries = lib.foldl' (
    acc: spec:
    if spec.enable then
      acc
      // lib.listToAttrs (
        lib.concatMap (
          targetDir:
          map (skill: {
            name = "${targetDir}/${skill.name}";
            value = {
              source = skill.path;
              recursive = true;
            };
          }) spec.skills
        ) cfg.targetDirs
      )
    else
      acc
  ) { } (lib.attrValues sourcesSpec);

  # Construction d'un plugin natif Antigravity (AGY) minimal via linkFarm
  mkAgyPlugin =
    name: spec:
    let
      generatedManifest = pkgs.writeText "${name}-plugin.json" (builtins.toJSON spec.metadata);
      manifestEntry =
        if spec.manifest != null then
          [
            {
              name = ".antigravity-plugin/plugin.json";
              path = spec.manifest;
            }
          ]
        else
          [
            {
              name = "plugin.json";
              path = generatedManifest;
            }
          ];
      skillEntries = map (skill: {
        name = "skills/${skill.name}";
        inherit (skill) path;
      }) spec.skills;
    in
    pkgs.linkFarm "agy-plugin-${name}" (manifestEntry ++ spec.extraEntries ++ skillEntries);

  # Projection par source en plugins natifs Antigravity (~/.gemini/config/plugins/<source>/)
  agyPluginEntries = lib.optionalAttrs cfg.agyPlugins.enable (
    lib.concatMapAttrs (
      name: spec:
      if spec.enable && spec.skills != [ ] then
        {
          "${cfg.agyPlugins.dir}/${name}" = {
            source = mkAgyPlugin name spec;
            recursive = true;
          };
        }
      else
        { }
    ) sourcesSpec
  );

in
{
  options.my.features.ai.agent-skills = {
    enable = lib.mkEnableOption "Gestion reproductible et déclarative des Agent Skills et plugins (AGY, OpenCode)";

    targetDirs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        ".config/opencode/skills"
      ];
      description = "Répertoires cibles plats (relatifs au HOME) où projeter les skills (ex: OpenCode).";
    };

    agyPlugins = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Projeter chaque source activée comme plugin natif Antigravity (AGY).";
      };
      dir = lib.mkOption {
        type = lib.types.str;
        default = ".gemini/config/plugins";
        description = "Répertoire cible (relatif au HOME) des plugins Antigravity (AGY).";
      };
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

    # Projection immuable en plugins AGY (~/.gemini/config/plugins/<source>/) et en skills plats (~/.config/opencode/skills/)
    home.file = flatSkillEntries // agyPluginEntries;
  };
}
