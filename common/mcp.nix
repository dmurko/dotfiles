{ lib, niteo-agents }:
let
  paddleAccounts = [ "wordform" ];
  permissions = import ./mcp-permissions.nix { inherit lib; };
in
{
  permissions = permissions.claude;

  module =
    { config, pkgs, ... }:
    let
      secretsFile = "${config.home.homeDirectory}/ai-os/Code/dotfiles/.secrets.env";
      servers =
        niteo-agents.lib.mcpServers pkgs
        // lib.optionalAttrs (lib.versionAtLeast pkgs.python3Packages.mcp.version "2") {
          # ImageSorcery uses FastMCP 2, which requires the MCP 1.x SDK.
          # https://github.com/teamniteo/agents/issues/72
          imagesorcery-mcp.command = lib.getExe (
            (niteo-agents.lib.mcpPackages pkgs).imagesorcery-mcp.override {
              fastmcp = (niteo-agents.lib.mcpPackages pkgs).fastmcp.override {
                mcp = pkgs.python3Packages.mcp_1;
              };
            }
          );
        }
        // {
          # OAuth: authenticate via `/mcp` in Claude Code after rebuild.
          # https://docs.ahrefs.com/mcp/docs/claude-code
          ahrefs = {
            type = "http";
            url = "https://api.ahrefs.com/mcp/mcp";
          };

          # Google Search Console MCP (service account: no token expiry).
          # The account needs Restricted access on each Search Console property.
          # https://suganthan.com/blog/google-search-console-mcp-server/
          gsc = {
            command = "${pkgs.nodejs}/bin/npx";
            args = [
              "-y"
              "suganthan-gsc-mcp"
            ];
            env = {
              GSC_AUTH_MODE = "service_account";
              GSC_KEY_FILE = "\${GSC_KEY_FILE:-${config.home.homeDirectory}/.config/gsc/service-account.json}";
              GSC_SITE_URL = "\${GSC_SITE_URL:-sc-domain:niteo.co}";
            };
          };

          # Plausible Analytics MCP (remote hosted by Sentry).
          # https://github.com/getsentry/plausible-mcp
          plausible = {
            type = "http";
            url = "https://plausible-mcp.sentry.dev/mcp";
            headers = {
              Authorization = "Bearer \${PLAUSIBLE_API_KEY}";
            };
          };

          # Monid MCP (remote, OAuth via /mcp).
          monid = {
            type = "http";
            url = "https://mcp.monid.ai/v1";
          };

          # Looot MCP (remote, OAuth via /mcp).
          # https://docs.looot.ai/connect/claude-code
          looot = {
            type = "http";
            url = "https://api.looot.ai/mcp";
          };

          # Details MCP (remote, OAuth via /mcp).
          details = {
            type = "http";
            url = "https://api.details.so/mcp";
          };

          # Postale.io mailbox (IMAP/SMTP): our own stdlib-only server.
          # send_email always asks first, see mcp-permissions.nix.
          postale = {
            command = "${pkgs.python3}/bin/python3";
            args = [ "${../pkgs/postale-mcp/server.py}" ];
            env = {
              POSTALE_USER = "\${POSTALE_USER}";
              POSTALE_PASSWORD = "\${POSTALE_PASSWORD}";
              POSTALE_NAME = "Dean C.";
            };
          };

          # info@niteo.co, read for incoming invoices. Read-only: the server
          # drops send_email, and permission rules deny it as well.
          postale-info = {
            command = "${pkgs.python3}/bin/python3";
            args = [ "${../pkgs/postale-mcp/server.py}" ];
            env = {
              POSTALE_USER = "\${POSTALE_INFO_USER}";
              POSTALE_PASSWORD = "\${POSTALE_INFO_PASSWORD}";
              POSTALE_READ_ONLY = "1";
            };
          };

          # Meta Ads MCP (Meta-hosted; OAuth via /mcp, Facebook Login for Business).
          # Every write tool asks first, see mcp-permissions.nix.
          # https://developers.facebook.com/documentation/ads-commerce/ads-ai-connectors/ads-mcp-server/ads-mcp-server-get-started
          ads-facebook = {
            type = "http";
            url = "https://mcp.facebook.com/ads";
          };

          # FirstPromoter MCP (hosted; OAuth via /mcp). Read-only: every write
          # tool is denied, see mcp-permissions.nix.
          # https://docs.firstpromoter.com/mcp/overview
          firstpromoter = {
            type = "http";
            url = "https://mcp.firstpromoter.com";
          };

          # Google Ads MCP (AdLoop, runs locally; MIT). OAuth client from our own
          # Google Cloud project. Config, client and token live in the Marketing
          # Work folder's git-ignored .adloop/ (config.yaml points to the other two).
          # Pinned to a release older than the 7-day uv cooldown below. Changes
          # apply only through the tools in mcp-permissions.nix, which ask first.
          # https://github.com/kLOsk/adloop
          ads-google = {
            command = "${pkgs.uv}/bin/uvx";
            args = [ "adloop@0.41.2" ];
            env = {
              ADLOOP_TOOLSETS = "ads";
              ADLOOP_CONFIG = "${config.home.homeDirectory}/ai-os/Ops/marketeer/.adloop/config.yaml";
            };
          };

          # LinkedIn Ads MCP (liads-mcp-server, ours; MIT). OAuth client from our own
          # LinkedIn developer app. Config, client, token and audit log live in the
          # Marketing Work folder's git-ignored .liads/. Pinned to a commit; drafts by
          # default, budget caps in config.yaml. Changes apply only through the tool in
          # mcp-permissions.nix, which asks first.
          # https://github.com/teamniteo/liads-mcp-server
          ads-linkedin = {
            command = "${pkgs.uv}/bin/uvx";
            args = [
              "--from"
              "git+https://github.com/teamniteo/liads-mcp-server@b754705b3d8843a839cf67a380fed2c8099038aa"
              "liads-mcp-server"
            ];
            env = {
              LIADS_CONFIG = "${config.home.homeDirectory}/ai-os/Ops/marketeer/.liads/config.yaml";
            };
          };
        }
        # Paddle takes one API key per server. Scope each PADDLE_<ACCOUNT>_API_KEY
        # to read access in Paddle and export it from .secrets.env.
        # Paddle Classic isn't supported. Pinned to a release older than the 7-day
        # npm cooldown.
        # https://github.com/PaddleHQ/paddle-mcp-server
        // builtins.listToAttrs (
          map (a: {
            name = "paddle-${a}";
            value = {
              command = "${pkgs.nodejs}/bin/npx";
              args = [
                "-y"
                "@paddle/paddle-mcp@0.1.6"
                "--tools=read-only"
              ];
              env = {
                PADDLE_API_KEY = "\${PADDLE_${lib.toUpper a}_API_KEY}";
                PADDLE_ENVIRONMENT = "production";
              };
            };
          }) paddleAccounts
        );

      # Codex forwards environment variables by name and does not expand
      # Claude's placeholders. Rename credentials only in the child that needs them.
      translated = niteo-agents.lib.toCodexMcp pkgs servers;
      withEnv =
        name: variables: setup:
        translated.${name}
        // {
          env_vars = variables;
          command = toString (
            pkgs.writeShellScript "codex-${name}" ''
              ${setup}
              exec ${servers.${name}.command} "$@"
            ''
          );
        };
      codexServers =
        translated
        // {
          inherit (niteo-agents.lib.codexMcpServers pkgs { inherit secretsFile; }) prometheus;
          plausible = {
            inherit (servers.plausible) url;
            bearer_token_env_var = "PLAUSIBLE_API_KEY";
          };
          help-scout = translated.help-scout // {
            env_vars = [
              "HELPSCOUT_APP_ID"
              "HELPSCOUT_APP_SECRET"
            ];
          };
          postale-info = withEnv "postale-info" [ "POSTALE_INFO_PASSWORD" "POSTALE_INFO_USER" ] ''
            export POSTALE_USER="${servers.postale-info.env.POSTALE_USER}"
            export POSTALE_PASSWORD="${servers.postale-info.env.POSTALE_PASSWORD}"
          '';
          gsc =
            (withEnv "gsc" [ "GSC_KEY_FILE" "GSC_SITE_URL" ] ''
              export GSC_KEY_FILE="${servers.gsc.env.GSC_KEY_FILE}"
              export GSC_SITE_URL="${servers.gsc.env.GSC_SITE_URL}"
            '')
            // {
              env = { inherit (servers.gsc.env) GSC_AUTH_MODE; };
            };
        }
        // builtins.listToAttrs (
          map (
            account:
            let
              name = "paddle-${account}";
              key = "PADDLE_${lib.toUpper account}_API_KEY";
            in
            lib.nameValuePair name (
              withEnv name [ key ] ''
                export PADDLE_API_KEY="${servers.${name}.env.PADDLE_API_KEY}"
              ''
            )
          ) paddleAccounts
        );
    in
    {
      programs = {
        claude-code.mcpServers = servers;
        codex.settings.mcp_servers = lib.mkIf config.programs.codex.enable (
          lib.recursiveUpdate codexServers permissions.codex
        );
        zsh.initContent = ''
          [[ -f "${secretsFile}" ]] && source "${secretsFile}"
        '';
      };
    };
}
