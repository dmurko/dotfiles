# https://github.com/teamniteo/minimax-mcp-extension
{
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_24,
}:
buildNpmPackage {
  pname = "minimax-mcp-server";
  version = "1.5.0-unstable-2026-12-07";

  src = fetchFromGitHub {
    owner = "teamniteo";
    repo = "minimax-mcp-extension";
    rev = "5486756f4448342d64a62c5163e06a93f1feaa29";
    hash = "sha256-ILp5p4qFfDLsyJyw+qa2Nh9QO2/bIAwtwslQvXD4KJ8=";
  };
  npmDepsHash = "sha256-qifYnRZQ1DCtRCOgU51RNbOziizytVh/N6WM+wshYgo=";
  nodejs = nodejs_24;

  meta.mainProgram = "minimax-mcp-server";
}
