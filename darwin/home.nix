{
  commonModules,
  devenv,
  hakuto,
  llm-agents,
  passlet,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    commonModules.direnv
    commonModules.files
    commonModules.gitconfig
    commonModules.mcp.module
    commonModules.tools
    commonModules.vim
    commonModules.zsh
    passlet.homeManagerModules.default
  ];

  home = {
    homeDirectory = lib.mkForce "/Users/dejanmurko";
    stateVersion = "25.11";
    packages = [
      devenv.packages.aarch64-darwin.devenv

      # Accounting MCP servers. Only the commands are installed here: mayet-ops
      # and niteo-ops configure them per company in their own .mcp.json.
      (pkgs.callPackage ../pkgs/minimax-mcp-server { })
      (pkgs.callPackage ../pkgs/xero-mcp-server { })
    ];

    # Claude Code rewrites the marketplace file during refresh.
    file."${config.programs.claude-code.configDir}/plugins/known_marketplaces.json".force = true;
    file.".editor" = {
      executable = true;
      text = ''
        #!/bin/bash
        # https://github.com/microsoft/vscode/issues/68579#issuecomment-463039009
        code --wait "$@"
        open -a Terminal
      '';
    };
  };

  programs = {
    home-manager.enable = true;
    passlet = {
      enable = true;
      service.tailscale = true;
      plugins.claude-code.enable = true;
    };
    ssh = {
      enable = true;
      enableDefaultConfig = false;

      settings = {
        "*" = {
          IdentityAgent = "/Users/dejanmurko/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
        };

        "cruncher" = {
          HostName = "cruncher";
          User = "dmurko";
          ForwardAgent = true;
        };

        "ai-dmurko" = {
          HostName = "ai-dmurko.containers";
          ProxyJump = "cruncher";
          User = "dmurko";
        };
      };
    };

    zsh = {
      sessionVariables.EDITOR = "~/.editor";
      shellAliases = {
        nixre = "/Applications/Privileges.app/Contents/MacOS/PrivilegesCLI --add && sudo darwin-rebuild switch --flake ~/ai-os/Code/dotfiles#Dejans-Air";
        nixcfg = "code ~/ai-os/Code/dotfiles";
        # Root's GC doesn't see per-user profiles in ~/.local/state/nix/profiles:
        # drop their old generations first, then collect once.
        nixgc = "for p in ~/.local/state/nix/profiles/*(N); do [[ $p == *-link ]] || nix-env -p $p --delete-generations old; done; sudo nix-collect-garbage -d";
      };
      initContent = lib.mkAfter ''
        function edithosts {
            export EDITOR="code --wait"
            sudo -e /etc/hosts
            echo "* Successfully edited /etc/hosts"
            sudo dscacheutil -flushcache && echo "* Flushed local DNS cache"
        }
      '';
    };

    claude-code = {
      enable = true;
      package = llm-agents.packages.aarch64-darwin.claude-code;
      marketplaces.hakuto = hakuto;
      settings = {
        enabledPlugins = {
          "hakuto@hakuto" = true;

          # Auto-installed by Claude Code from the official marketplace.
          # Declared here so its auto-install doesn't rewrite settings.json.
          "skill-creator@claude-plugins-official" = true;
        };

        permissions.defaultMode = "auto";

        includeCoAuthoredBy = false;

        # Prevent auto-starting Remote Control
        remoteControlAtStartup = false;

        # Claude Code writes these back into ~/.claude/settings.json itself.
        # Declaring them with the values it already wants means it has no
        # reason to rewrite the file and clobber everything else in it.
        theme = "dark";
        tui = "fullscreen";
      };

      context = commonModules.personalContext;
    };
  };
}
