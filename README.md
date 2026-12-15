# dotfiles

My Mac and server accounts share Home Manager modules from [common](common). The flake exports them as `lib.direnv`, `lib.files`, `lib.gitconfig`, `lib.tools`, `lib.vim` and `lib.zsh`. [darwin](darwin) contains the Mac settings, SSH configuration and desktop integrations.

## Agents on cruncher

The server imports `lib.mcp.module` for Claude Code and Codex and appends `lib.personalContext` to both agents’ instructions. [MCP permissions](common/mcp-permissions.nix) define the tools that require approval or stay disabled. The Mac installs `lib.mcp.permissions` as managed Claude Code settings. On cruncher those settings apply only to my account.

Keep credentials out of Git and the Nix store. Export API keys and mailbox credentials in `~/ai-os/Code/dotfiles/.secrets.env` on each machine that needs them. Google Search Console defaults to `~/.config/gsc/service-account.json`. Google Ads and LinkedIn Ads use `.adloop/config.yaml` and `.liads/config.yaml` under `~/ai-os/Ops/marketeer`.

Open a fresh Zsh session after changing credentials. Authenticate OAuth services separately in each client with `/mcp` in Claude Code and `codex mcp login <server>` in Codex.

## Mac setup

To install nix-darwin I’ve followed these instructions: 
- Setting up Nix on macOS.
- Install nix using Determinate System’s shell installer BUT select Nix from the official nixos.org repo and not Determinate Nix.

The idea is to use only nix-darwin to control macos settings and packages. Don’t use homebrew (because with this setup you won’t need it).

Once you’ve installed and configured nix-darwin you should also add home-manager.

## Commands

To open and edit .nix config run
```bash
nixcfg
```

To apply the changes run
```bash
nixre
```

To reclaim some disk space run
```bash
nixgc
```
## Update

Go to
```
cd ~/ai-os/Code/dotfiles
```

Run
```
nix flake update
```

`nixre` asks for Privileges escalation before rebuilding:
```
nixre
```

## Passlet on cruncher

Run `nixre` on the Mac to enable Passlet's Tailscale listener. Tailscale must be connected to the Niteo tailnet.

Run `passlet approver pair` on the Mac, then run its printed Tailscale pairing command on cruncher. Use the command containing `https://` and port `17400`, not the default-socket command. Approve pairing on the Mac, then run `passlet doctor` on cruncher to verify access. If no Tailscale command appears, run `passlet approver doctor` on the Mac to diagnose the listener and forwarding.

## Commit changes

Open dotfiles in VS Code

```
code ~/ai-os/Code/dotfiles
```

Commit changes via Code to GitHub.
