import ../template.nix
// {

  system = "x86_64-linux";
  isDarwin = false;

  tags = [
    "vps"
    "cloud"
  ];

  # Features d intention
  features = {
    zsh.enable = true;
    infrastructure = {
      observability = {
        enable = true;
        role = "agent";
        scrapeAddress = "100.87.11.46";
      };
      postgresql = {
        enable = true;
        databases = [
          "opentofu"
        ];
        resticEnable = true;
      };
      forgejo = {
        enable = true;
        oidc.enable = true;
      };
      pacer = {
        enable = true;
        subdomain = "pacer";
        oidc = {
          enable = true;
          allowedSubjects = [ "3387ce1d-45e1-41c1-a2ed-058f196ca2cc" ];
        };
      };
      pocket-id = {
        enable = true;
        subdomain = "id";
        public = true;
      };
      security.crowdsec = {
        enable = true;
      };
      tailscale = {
        enable = true;
        isExitNode = true;
      };
    };
  };

  bundles = {
    base-server.enable = true;
  };
}
