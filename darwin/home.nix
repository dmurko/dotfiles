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
let
  # Pi invokes its shell tool as `<shellPath> -c <command>`, non-interactively,
  # so ~/.zshrc (nixre, aliases, PATH) never loads. Route through an
  # interactive zsh instead: `!` commands and the bash tool then behave like
  # a terminal.
  piZsh = pkgs.writeShellScript "pi-zsh" ''
    if [ "$1" = "-c" ]; then shift; fi
    exec ${pkgs.zsh}/bin/zsh -i -c "$1"
  '';
in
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

    # Pi runs only qwen4, served by Ollama on the ThinkStation over Tailscale.
    # The wrapper hides OPENAI_API_KEY, and the pi-thinkstation-only.ts
    # extension quits Pi before a request can leave for any other provider,
    # whatever keys or logins it finds.
    pi-coding-agent = {
      enable = true;

      # Pi offers every provider it finds a key for. Hide ours, so it can only
      # ever run the local model.
      package = pkgs.writeShellScriptBin "pi" ''
        unset OPENAI_API_KEY
        exec ${lib.getExe llm-agents.packages.aarch64-darwin.pi} "$@"
      '';

      models.providers.thinkstation = {
        baseUrl = "http://thinkstationpgx-0f71.taile9fc7a.ts.net:11434/v1";
        api = "openai-completions";
        # Ollama ignores the key, but Pi lists no model without one.
        apiKey = "ollama";
        models = [
          {
            id = "qwen4";
            reasoning = true;
            input = [
              "text"
              "image"
            ];
            contextWindow = 262144;
          }
        ];
      };

      settings = {
        defaultProvider = "thinkstation";
        defaultModel = "qwen4";
        enabledModels = [ "thinkstation/qwen4" ];
        shellPath = "${piZsh}";

        # Pi has no setting that limits it to one provider, and offers every one
        # it finds credentials for. This quits before a request leaves for any
        # other.
        extensions = [ "${../common/pi-thinkstation-only.ts}" ];
      };
    };
  };
}
