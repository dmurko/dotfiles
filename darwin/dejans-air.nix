{
  self,
  pkgs-unstable,
  permissions,
}:
{ pkgs, ... }:
let
  # Claude Code rewrites settings.json, so keep the cleanup hook and MCP
  # permissions in the root-owned managed settings.
  claudeHooks = {
    # On exit: delete the session's scratchpad and skill-creator eval
    # workspaces (<skill>-workspace), stop servers and databases it
    # started, and remove the worktrees and local branches it created (only
    # if nothing would be lost). Logs to ~/.claude/session-cleanup.log.
    # Backgrounded by the shell so the hook returns before Python starts;
    # Claude Code cancels SessionEnd hooks that are still running on exit.
    # nohup: closing the terminal must not kill it before it detaches.
    # $PPID is Claude Code, so a /clear can be cleaned up when the window ends.
    # stdin goes through fd 3 because some shells (dash) give background
    # commands /dev/null as stdin before applying `<&0`. Errors go to the log.
    SessionEnd = [
      {
        hooks = [
          {
            type = "command";
            command = "exec 3<&0; nohup ${pkgs-unstable.python3}/bin/python3 -I ${../pkgs/claude-session-cleanup/cleanup.py} ${pkgs-unstable.git}/bin/git \"$PPID\" <&3 3<&- >/dev/null 2>>\"$HOME/.claude/session-cleanup.log\" &";
          }
        ];
      }
    ];
  };
in
{
  # Enable touch ID authentication for sudo.
  security.pam.services.sudo_local.touchIdAuth = true;

  # Distrust roots of the compromised eMudhra intermediates (Oct 2026), as CLI
  # tools reading /etc/ssl/certs/ca-certificates.crt never check revocation.
  # Names as they appear in that file; a name missing from it fails the
  # build, so drop entries once NSS removes the root itself (emSign ECC
  # Root CA - G3 went in NSS 3.131.1).
  # https://paretosecurity.com/mac/checks/compromised-ca
  security.pki.caCertificateBlacklist = [
    "Comodo AAA Services root" # AAA Certificate Services
  ];

  networking = {
    hostName = "Dejans-Air";
    applicationFirewall.enable = true;
    applicationFirewall.enableStealthMode = true;
  };

  system = {
    primaryUser = "dejanmurko";
    configurationRevision = self.rev or self.dirtyRev or null;
    stateVersion = 6;
    keyboard.enableKeyMapping = true;
    keyboard.nonUS.remapTilde = true;
    defaults = {
      dock = {
        autohide = true;
        orientation = "left";
        tilesize = 40;
      };
      finder = {
        _FXShowPosixPathInTitle = false;
        AppleShowAllExtensions = true;
        AppleShowAllFiles = false;
        ShowPathbar = true;
        ShowStatusBar = true;
        FXPreferredViewStyle = "clmv";
        FXDefaultSearchScope = "SCcf"; # search current folder by default
        FXEnableExtensionChangeWarning = false;
      };
      loginwindow.GuestEnabled = false;
      NSGlobalDomain = {
        AppleShowScrollBars = "WhenScrolling";
        AppleScrollerPagingBehavior = true;
        InitialKeyRepeat = 15;
        KeyRepeat = 2;
        AppleKeyboardUIMode = 3;
        NSNavPanelExpandedStateForSaveMode = true;
        NSNavPanelExpandedStateForSaveMode2 = true;
        NSTableViewDefaultSizeMode = 2;
        PMPrintingExpandedStateForPrint = true;
        PMPrintingExpandedStateForPrint2 = true;
      };
      trackpad.FirstClickThreshold = 0;
      trackpad.SecondClickThreshold = 0;
      screencapture.disable-shadow = false;
      screensaver.askForPasswordDelay = 1;
    };

    activationScripts.postActivation.text = ''
      echo "* Installing Claude Code managed settings" >&2
      mkdir -p "/Library/Application Support/ClaudeCode"
      install -m 0644 -o root -g wheel \
        ${
          pkgs.writeText "claude-managed-settings.json" (
            builtins.toJSON {
              hooks = claudeHooks;
              inherit permissions;
            }
          )
        } \
        "/Library/Application Support/ClaudeCode/managed-settings.json"
    '';
  };

  nix = {
    package = pkgs.nix;
    channel.enable = false;
    optimise.automatic = true;
    settings = {
      trusted-users = [ "@admin dejanmurko" ];
      nix-path = [ "nixpkgs=flake:nixpkgs" ];
      log-lines = 25;
      experimental-features = "nix-command flakes";
      netrc-file = "/Users/dejanmurko/.config/nix/netrc";
      substituters = [
        "https://cache.nixos.org"
        "https://devenv.cachix.org"
        "https://niteo.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        "niteo.cachix.org-1:GUFNjJDCE199FDtgkG3ECLrAInFZEDJW2jq2BUQBFYY="
      ];
    };
  };

  nixpkgs = {
    hostPlatform = "aarch64-darwin";
    config.allowUnfree = true;

    # Enable CGO for direnv (required for -linkmode=external)
    overlays = [
      (_final: prev: {
        direnv = prev.direnv.overrideAttrs (old: {
          env = (old.env or { }) // {
            CGO_ENABLED = 1;
          };
          doCheck = false;
        });
      })
    ];
  };
}
