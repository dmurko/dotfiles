{ pkgs, ... }:
{
  programs.bat.enable = true;
  programs.htop.enable = true;
  home.sessionPath = [ "$HOME/.local/bin" ];
  home.packages = with pkgs; [
    atuin
    cachix
    gh
    nodejs_24
    python3
    (writeShellApplication {
      name = "devclean";
      runtimeInputs = [ uv ];
      text = builtins.readFile ../pkgs/devclean/devclean.sh;
    })
  ];
}
