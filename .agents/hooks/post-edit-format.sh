#!/usr/bin/env bash
set -uo pipefail

payload="$(cat)"

# Contrat protojson strict : toujours renvoyer {} sur stdout
finish() {
  printf '{}\n'
  exit 0
}

command -v jq >/dev/null 2>&1 || finish

# Ignorer si l'outil a échoué
err="$(printf '%s' "$payload" | jq -r '.error // empty' 2>/dev/null || true)"
[ -z "$err" ] || finish

# Extraire le chemin du fichier modifié (agy CLI: Path, Antigravity 2.0/IDE: TargetFile)
file_path="$(printf '%s' "$payload" | jq -r '.toolCall.args.Path // .toolCall.args.TargetFile // empty' 2>/dev/null || true)"
[ -n "$file_path" ] && [ -f "$file_path" ] || finish

# Exclusions alignées sur treefmt (flake.nix) et la sécurité SOPS
case "$file_path" in
  */.git/* | */os/secrets/* | */.agents/* | */.direnv/* | */flake.lock)
    finish
    ;;
esac

case "$file_path" in
  *.nix)
    command -v nixfmt >/dev/null 2>&1 && nixfmt "$file_path" >/dev/null 2>&1 || true
    ;;
  *.tf | *.tfvars)
    command -v tofu >/dev/null 2>&1 && tofu fmt "$file_path" >/dev/null 2>&1 || true
    ;;
  *.md | *.json | *.yml | *.yaml)
    command -v prettier >/dev/null 2>&1 && prettier --write "$file_path" >/dev/null 2>&1 || true
    ;;
esac

finish
