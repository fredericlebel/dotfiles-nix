{
  description = "Environnement de développement isolé pour nix-config";

  inputs = {
    # On reste sur unstable pour avoir les dernières versions des outils
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    # On importe colmena séparément pour garantir la compatibilité
    colmena.url = "github:zhaofengli/colmena";
    colmena.inputs.nixpkgs.follows = "nixpkgs";

    # Hooks pre-commit déclaratifs (binaires épinglés dans /nix/store, fiables dans .worktrees/)
    git-hooks.url = "github:cachix/git-hooks.nix";
    git-hooks.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      colmena,
      git-hooks,
      ...
    }:
    let
      # On supporte tes deux architectures
      systems = [
        "aarch64-darwin"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          pre-commit-check = git-hooks.lib.${system}.run {
            src = ./.;
            hooks = {
              nixfmt = {
                enable = true;
                excludes = [
                  "^\\.agents/"
                  "^\\.worktrees/"
                ];
              };
              statix = {
                enable = true;
                excludes = [
                  "^\\.agents/"
                  "^\\.worktrees/"
                ];
              };
              deadnix = {
                enable = true;
                excludes = [
                  "^\\.agents/"
                  "^\\.worktrees/"
                ];
              };
              prettier = {
                enable = true;
                excludes = [
                  "^\\.agents/"
                  "^\\.worktrees/"
                  "^os/secrets/"
                  "^flake\\.lock$"
                  "\\.lock$"
                ];
              };
              tofu-fmt = {
                enable = true;
                name = "tofu-fmt";
                entry = "${pkgs.opentofu}/bin/tofu fmt -check";
                files = "\\.tf(vars)?$";
                pass_filenames = true;
              };
              just-syntax = {
                enable = true;
                name = "just-syntax";
                entry = "${pkgs.bash}/bin/bash -c '${pkgs.just}/bin/just --summary >/dev/null'";
                files = "^justfile$";
                pass_filenames = false;
              };
              gitleaks = {
                enable = true;
                name = "gitleaks";
                entry = "${pkgs.bash}/bin/bash -c 'if [ -f .gitleaks.toml ]; then exec ${pkgs.gitleaks}/bin/gitleaks protect --staged --no-banner --config .gitleaks.toml; else exec ${pkgs.gitleaks}/bin/gitleaks protect --staged --no-banner; fi'";
                pass_filenames = false;
              };
              sops-encrypted-check = {
                enable = true;
                name = "sops-encrypted-check";
                entry = "${pkgs.bash}/bin/bash -c 'for f in \"$@\"; do grep -q \"^sops:\" \"$f\" || { echo \"❌ Secret non chiffré SOPS détecté: $f\" >&2; exit 1; }; done' --";
                files = "^os/secrets/.*\\.yaml$";
                pass_filenames = true;
              };
            };
          };
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          preCommitCheck = self.checks.${system}.pre-commit-check;
        in
        {
          default = pkgs.mkShell {
            name = "nix-config-dev-shell";

            # On utilise nativeBuildInputs pour les outils CLI
            nativeBuildInputs = [
              pkgs.just
              pkgs.treefmt
              pkgs.nixfmt
              pkgs.prettier
              pkgs.gitleaks
              pkgs.opentofu
              pkgs.sops
              pkgs.ssh-to-age
              pkgs.git
              pkgs.statix
              pkgs.deadnix
              pkgs.nh
              pkgs.nix-output-monitor
              # On récupère colmena via son propre input pour être safe
              colmena.packages.${system}.colmena
            ]
            ++ preCommitCheck.enabledPackages;

            shellHook = ''
              ${preCommitCheck.shellHook}
              echo "🛡️  Environnement de dev ISOLÉ chargé (nix/dev)"
              echo "🚀 Outils prêts : colmena, just, treefmt, prettier, gitleaks, sops, nh, statix"
            '';
          };
        }
      );
    };
}
