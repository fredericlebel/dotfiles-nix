(import ../template.nix)
// {

  system = "aarch64-darwin";
  isDarwin = true;
  deployment = null;

  tags = [
    "laptop"
    "macos"
  ];

  # Features d intention
  features = {
    zsh.enable = true;
    aerospace.enable = true;
    logseq.enable = true;
    ai.antigravity.app.enable = true;
    ai.opencode.enable = true;
    terminals.ghostty.enable = true;
    terminals.rex.enable = true;
    editors.vscode = {
      enable = true;
      insiders.enable = true;
    };
  };

  bundles = {
    laptop.enable = true;
  };
}
