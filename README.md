# dotfiles

This are my dotfiles. Well actually this is my nix-darwin config which also contains dotfiles.

To install nix-darwin I’ve followed these instructions: 
- Setting up Nix on macOS.
- Install nix using Determinate System’s shell installer BUT select Nix from the official nixos.org repo and not Determinate Nix.

The idea is to use only nix-darwin to control macos settings and packages. Don’t use homebrew (because with this setup you won’t need it).

Once you’ve installed and configured nix-darwin you should also add home-manager.

For an example of dotfiles look at zupo’s repo.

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
cd ~/Work/dotfiles
```

Run
```
nix flake update
```

Activate Privileges. Then
```
nixre
```

## Passlet on cruncher

Run `nixre` on the Mac to install Passlet and enable its Tailscale listener. Tailscale must be connected to the Niteo tailnet. If Passlet was installed through Homebrew, uninstall that cask before activating the Nix-managed service.

Run `passlet approver pair` on the Mac, then run its printed Tailscale pairing command on cruncher. Use the command containing `https://` and port `17400`, not the default-socket command. Approve pairing on the Mac, then run `passlet doctor` on cruncher to verify access. If no Tailscale command appears, run `passlet approver doctor` on the Mac to diagnose the listener and forwarding.

## Commit changes

Open dotfiles in VS Code

```
code ~/Work/dotfiles
```

Commit changes via Code to GitHub.
