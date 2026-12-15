# Niteo's fork of Xero's MCP server: adds the PKCE login, the org pinned by
# name and the restricted write mode. Pin commits from the fork's main only.
# https://github.com/teamniteo/xero-mcp-server
{
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_24,
}:
buildNpmPackage {
  pname = "xero-mcp-server";
  version = "0.0.18-unstable-2026-12-07";

  src = fetchFromGitHub {
    owner = "teamniteo";
    repo = "xero-mcp-server";
    rev = "76144683b613145029a09b0e73e897b939cbf75d";
    hash = "sha256-9zNKgB1mUG03MzXhad0IfdJqHuh6OX+5P0IXnreeYyE=";
  };
  npmDepsHash = "sha256-qcTmT2SZ5jI/mF3ZhQGd0Q2e+JR4f3fKyWKcXlC/NEE=";
  nodejs = nodejs_24;

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    npm test
    runHook postCheck
  '';

  # The install hook keeps the npm scope in the command's path.
  postInstall = ''
    mv $out/bin/@xeroapi/xero-mcp-server $out/bin/xero-mcp-server
    rmdir $out/bin/@xeroapi
  '';

  meta.mainProgram = "xero-mcp-server";
}
