{
  description = "dmurko's Mac and shared Home Manager modules";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.follows = "llm-agents/nixpkgs";
    nix-darwin.url = "github:LnL7/nix-darwin/nix-darwin-26.11";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/release-26.11";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Shared Claude Code configuration for Niteo
    niteo-agents.url = "github:teamniteo/agents";
    niteo-agents.inputs.mcp-nixos.follows = "mcp-nixos";
    mcp-nixos.url = "github:utensils/mcp-nixos/v2.3.1";

    # LLM agents (claude-code, codex, etc.) - daily updated builds
    llm-agents.url = "github:numtide/llm-agents.nix";

    devenv.url = "github:cachix/devenv";

    passlet.url = "github:ParetoSecurity/passlet";
    passlet.inputs.nixpkgs.follows = "nixpkgs";

    # Niteo's Claude Code plugin marketplace; update with `nix flake update hakuto`
    hakuto = {
      url = "github:teamniteo/hakuto";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      nix-darwin,
      home-manager,
      niteo-agents,
      llm-agents,
      devenv,
      passlet,
      hakuto,
      ...
    }:
    let
      pkgs-unstable = import nixpkgs-unstable {
        system = "aarch64-darwin";
        config.allowUnfree = true;
      };

      commonModules = {
        direnv = import ./common/direnv.nix;
        files = import ./common/files.nix;
        gitconfig = import ./common/gitconfig.nix;
        mcp = import ./common/mcp.nix {
          inherit (nixpkgs) lib;
          inherit niteo-agents;
        };
        personalContext = builtins.readFile ./common/personal-context.md;
        tools = import ./common/tools.nix;
        vim = import ./common/vim.nix;
        zsh = import ./common/zsh.nix;
      };

      homeconfig = import ./darwin/home.nix {
        inherit
          commonModules
          devenv
          hakuto
          llm-agents
          passlet
          ;
      };
    in
    {
      lib = commonModules;
      inherit homeconfig;
      darwinConfigurations.Dejans-Air = nix-darwin.lib.darwinSystem {
        modules = [
          (import ./darwin/dejans-air.nix {
            inherit self pkgs-unstable;
            inherit (commonModules.mcp) permissions;
          })
          home-manager.darwinModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              users.dejanmurko = homeconfig;
              backupFileExtension = ".backup";
            };
          }
        ];
      };

      darwinPackages = self.darwinConfigurations.Dejans-Air.pkgs;
    };
}
