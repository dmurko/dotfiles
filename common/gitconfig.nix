_: {
  programs.git = {
    enable = true;
    settings = {
      user = {
        name = "Dejan Murko";
        email = "dmurko@users.noreply.github.com";
      };
      alias = {
        ap = "add -p";
        st = "status";
        ci = "commit";
        co = "checkout";
        df = "diff";
        l = "log";
        ll = "log -p";
        rehab = "reset origin/main --hard";
      };
      branch = {
        autosetuprebase = "always";
      };
      help = {
        autocorrect = 20;
      };
      init = {
        defaultBranch = "main";
      };
      push = {
        default = "simple";
      };
    };
    ignores = [
      # Packages: it's better to unpack these files and commit the raw source
      # git has its own built in compression methods
      "*.7z"
      "*.dmg"
      "*.gz"
      "*.iso"
      "*.jar"
      "*.rar"
      "*.tar"
      "*.zip"

      # OS generated files
      ".DS_Store"
      ".DS_Store?"
      "ehthumbs.db"
      "Icon\r"
      "Thumbs.db"

      # VS Code
      "vscode/History/"
      "vscode/globalStorage/"
      "vscode/workspaceStorage/"

      # Secrets
      "ssh_config_private"

      # AI tooling
      "**/.claude/settings.local.json"
    ];
  };

  programs.diff-so-fancy = {
    enable = true;
    enableGitIntegration = true;
  };
}
