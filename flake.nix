{
  description = "dmurko's nix-darwin system flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:LnL7/nix-darwin/nix-darwin-26.05";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Shared Claude Code configuration for Niteo
    niteo-agents.url = "github:teamniteo/agents";
    niteo-agents.inputs.mcp-nixos.follows = "mcp-nixos";
    mcp-nixos.url = "github:utensils/mcp-nixos/v2.3.1";

    # LLM agents (claude-code, codex, etc.) - daily updated builds
    llm-agents.url = "github:numtide/llm-agents.nix";

    devenv.url = "github:cachix/devenv";

    # Temporary, scoped GitHub credentials for coding agents, approved on this Mac
    # https://passlet.dev/get-started/
    passlet.url = "github:ParetoSecurity/passlet";
    passlet.inputs.nixpkgs.follows = "nixpkgs";

    # Niteo's Claude Code plugin marketplace; update with `nix flake update hakuto`
    hakuto = { url = "github:teamniteo/hakuto"; flake = false; };

  };

  outputs = inputs@{ self, nixpkgs, nixpkgs-unstable, nix-darwin, home-manager, niteo-agents, mcp-nixos, llm-agents, devenv, passlet, hakuto }:
  let

    pkgs-unstable = import nixpkgs-unstable {
      system = "aarch64-darwin";
      config.allowUnfree = true;
    };

    # Claude Code hooks: sounds on finish/attention and session cleanup on
    # exit.
    #
    # These are deployed through the root-owned managed-settings.json (see
    # `configuration` below) rather than programs.claude-code.settings. Claude
    # Code writes ~/.claude/settings.json itself - plugin installs, /config
    # toggles - and that write replaces the home-manager symlink with a fresh
    # file, silently dropping every key it doesn't manage. It never writes to
    # managed-settings.json, so hooks placed there survive.
    # CLAUDE_CODE_CERT_STORE: llm-agents' wrapper sets it to `system`, which on
    # darwin holds only the CA certificates in the login and System keychains,
    # not Apple's built-in roots. With any certificate there (e.g. Xcode's signing
    # intermediates) every TLS connection fails with UNABLE_TO_GET_ISSUER_CERT_LOCALLY.
    # Restore Claude Code's default stores. Our wrapper runs first, so the inner
    # `--set-default` leaves it alone.
    # TODO: remove when https://github.com/numtide/llm-agents.nix/pull/11169 is merged
    claudeCode = pkgs-unstable.symlinkJoin {
      name = "claude-code-wrapped";
      paths = [ llm-agents.packages.aarch64-darwin.claude-code ];
      nativeBuildInputs = [ pkgs-unstable.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/claude \
          --set-default CLAUDE_CODE_CERT_STORE bundled,system
      '';
    };

    # Meta Ads MCP write tools: each one asks first (managed settings below).
    # Names from Meta's ads-mcp-server tool docs, read 2026-11-18.
    metaAdsWriteTools = map (t: "mcp__plugin_claude-code-home-manager_ads-facebook__" + t) [
      "ads_create_campaign" "ads_create_ad_set" "ads_create_ad" "ads_create_creative"
      "ads_activate_entity" "ads_update_entity" "ads_boost_ig_post"
      "ads_create_custom_audience" "ads_update_custom_audience"
      "ads_update_custom_audience_users" "ads_delete_custom_audience"
      "ads_experiment_abtest_create_test" "ads_experiment_abtest_update_test"
      "ads_experiment_lift_create_test"
      "ads_pixel_event_create" "ads_pixel_event_update" "ads_pixel_event_delete"
      "ads_pixel_parameter_create" "ads_pixel_parameter_update" "ads_pixel_parameter_delete"
      "ads_catalog_create" "ads_catalog_update_catalog"
      "ads_catalog_product_create" "ads_catalog_update_product" "ads_catalog_delete_product"
      "ads_catalog_create_product_set" "ads_catalog_update_product_set" "ads_catalog_product_set_delete"
      "ads_catalog_create_product_feed" "ads_catalog_update_product_feed"
      "ads_catalog_create_product_feed_upload_session" "ads_catalog_product_feed_delete"
      "ads_catalog_create_feed_rule" "ads_catalog_product_feed_delete_rule"
      "ads_catalog_event_source_connect" "ads_catalog_event_source_disconnect"
      "ads_catalog_update_feed_rule"
      # Found on the live server 2026-11-18, not in Meta's docs.
      "ads_duplicate_entity" "ads_creative_update" "ads_creative_delete"
      "ads_creative_create_image_variations" "ads_creative_update_image_elements"
      "ads_creative_upload_local_image" "ads_creative_upload_media"
      "ads_create_upload_url" "ads_finalize_upload" "ads_finalize_local_ad_image_upload"
      "ads_delete_local_ad_image" "ads_dataset_create" "ads_dataset_update_automatic_matching"
    ];

    # Google Ads MCP (AdLoop): approve_change (the approval-card button) asks first.
    # confirm_and_apply doesn't: the ads-google skill gets one yes per batch in chat
    # (marketeer AGENTS.md). Checked in the adloop 0.41.2 wheel, 2026-11-18.
    googleAdsWriteTools = map (t: "mcp__plugin_claude-code-home-manager_ads-google__" + t) [
      "approve_change"
    ];

    # LinkedIn Ads MCP (liads-mcp-server): draft tools only store plans; the one
    # tool that changes LinkedIn asks first. Checked in liads-mcp-server b754705, 2026-11-26.
    linkedinAdsWriteTools = map (t: "mcp__plugin_claude-code-home-manager_ads-linkedin__" + t) [
      "confirm_and_apply"
    ];

    # Customer.io MCP deletes ask first. Writes don't: the copywriting skill
    # gets one yes for a whole build in chat (marketeer AGENTS.md).
    customerIoWriteTools = map (t: "mcp__plugin_claude-code-home-manager_customerio__" + t) [
      "cio_delete_api"
    ];

    # FirstPromoter MCP is read-only for us: every write tool is denied.
    # Names from docs.firstpromoter.com/mcp/tools, read 2026-11-18 (experimental
    # server; recheck the list when FirstPromoter adds tools).
    firstPromoterWriteTools = map (t: "mcp__plugin_claude-code-home-manager_firstpromoter__" + t) [
      "create_campaign" "update_campaign"
      "create_promoter" "update_promoter" "accept_promoter" "reject_promoter"
      "block_promoter" "add_promoter_to_campaign" "move_promoter_to_campaign"
      "assign_parent_promoter" "restore_promoter" "update_promoter_campaign"
      "mark_commission_fulfilled" "mark_commission_unfulfilled"
      "create_reward" "update_reward" "hide_reward"
      "create_promo_code" "update_promo_code" "archive_promo_code"
      "create_product" "update_product" "delete_product"
      "create_email" "update_email"
      # Seen on the live server 2026-11-18, not in the docs: a write tool, and
      # the loader that exposes the docs' write tools on demand.
      "create_contest" "get_more_tools"
    ];

    # Paddle MCP is read-only for us: the servers load only read tools
    # (--tools=read-only) and every write tool is denied as well. One server per
    # Paddle account, because the server takes one API key. Names from
    # @paddle/paddle-mcp 0.1.6 build/tools.js, read 2026-11-26; recheck on upgrade.
    paddleAccounts = [ "wordform" ];
    paddleWriteTools = builtins.concatMap (a: map (t: "mcp__plugin_claude-code-home-manager_paddle-${a}__" + t) [
      "create_product" "update_product" "create_price" "update_price" "preview_prices"
      "create_discount" "update_discount"
      "create_discount_group" "update_discount_group" "archive_discount_group"
      "create_customer" "update_customer" "create_address" "update_address"
      "create_business" "update_business"
      "create_transaction" "update_transaction" "preview_transaction_create" "revise_transaction"
      "create_adjustment"
      "update_subscription" "cancel_subscription" "pause_subscription" "resume_subscription"
      "activate_subscription" "preview_subscription_update"
      "create_subscription_charge" "preview_subscription_charge"
      "delete_saved_payment_method" "create_customer_portal_session"
      "create_notification_setting" "update_notification_setting" "delete_notification_setting"
      "replay_notification"
      "create_simulation" "update_simulation" "create_simulation_run" "replay_simulation_run_event"
      "create_report" "create_client_side_token" "revoke_client_side_token"
    ]) paddleAccounts;

    claudeSounds = "/Users/dejanmurko/Documents/Claude Sounds";
    claudeHooks = {
      Stop = [{
        hooks = [{
          type = "command";
          command = "afplay '${claudeSounds}/computer-chirp.wav'";
        }];
      }];
      Notification = [{
        hooks = [{
          type = "command";
          command = "afplay '${claudeSounds}/computer-beep.wav'";
        }];
      }];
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
      SessionEnd = [{
        hooks = [{
          type = "command";
          command = "exec 3<&0; nohup ${pkgs-unstable.python3}/bin/python3 -I ${./pkgs/claude-session-cleanup/cleanup.py} ${pkgs-unstable.git}/bin/git \"$PPID\" <&3 3<&- >/dev/null 2>>\"$HOME/.claude/session-cleanup.log\" &";
        }];
      }];
    };

    homeconfig = { config, pkgs, lib, ... }: {
      # Home Manager configuration
      # https://nix-community.github.io/home-manager/
      imports = [ passlet.homeManagerModules.default ];

      programs.passlet.enable = true;
      programs.passlet.plugins.claude-code.enable = true;
      programs.claude-code.marketplaces.hakuto = hakuto;
      # Passlet registers its marketplace via programs.claude-code.marketplaces,
      # which links this file; Claude Code rewrites it on marketplace refresh.
      # Overwrite it on switch instead of backing it up (backup collides).
      home.file."${config.programs.claude-code.configDir}/plugins/known_marketplaces.json".force = true;

      home.homeDirectory = lib.mkForce "/Users/dejanmurko";
      home.stateVersion = "25.11";
      programs.home-manager.enable = true;
      programs.htop.enable = true;
      programs.bat.enable = true;

      # Tools that install themselves, like herdr's own installer
      home.sessionPath = [ "$HOME/.local/bin" ];

      # Software I can't live without
      home.packages = with pkgs; [
        inputs.devenv.packages.aarch64-darwin.devenv
        cachix
        atuin
        bat
        gh
        nodejs_24
        # Python 3.10+ for Claude Code plugin hooks (security-guidance);
        # macOS /usr/bin/python3 is 3.9
        python3
        # Clean the uv cache and project build output; see devclean --help
        (writeShellApplication {
          name = "devclean";
          runtimeInputs = [ uv ];
          text = builtins.readFile ./pkgs/devclean/devclean.sh;
        })
      ];

      programs.vim.enable = true;

      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
      };

      programs.git = {
        enable = true;
        settings = {
          user = {
            name = "Dejan Murko";
            email = "dmurko@users.noreply.github.com";
          };
          alias = {
            ap = "add -p";
            st = "status";
            ci = "commit";
            co = "checkout";
            df = "diff";
            l = "log";
            ll = "log -p";
            rehab = "reset origin/main --hard";
          };
          branch = {
            autosetuprebase = "always";
          };
          help = {
            autocorrect = 20;
          };
          init = {
            defaultBranch = "main";
          };
          push = {
            default = "simple";
          };
        };
        ignores = [
          # Packages: it's better to unpack these files and commit the raw source
          # git has its own built in compression methods
          "*.7z"
          "*.dmg"
          "*.gz"
          "*.iso"
          "*.jar"
          "*.rar"
          "*.tar"
          "*.zip"

          # OS generated files
          ".DS_Store"
          ".DS_Store?"
          "ehthumbs.db"
          "Icon\r"
          "Thumbs.db"

          # VS Code
          "vscode/History/"
          "vscode/globalStorage/"
          "vscode/workspaceStorage/"

          # Secrets
          "ssh_config_private"

          # AI tooling
          "**/.claude/settings.local.json"
        ];
      };

      programs.diff-so-fancy = {
        enable = true;
        enableGitIntegration = true;
      };

      programs.ssh = {
        enable = true;
        enableDefaultConfig = false;

        settings."*" = {
          IdentityAgent = "/Users/dejanmurko/Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
        };

        settings."cruncher" = {
          HostName = "cruncher";
          User = "dmurko";
          ForwardAgent = true;
        };

        settings."ai-dmurko" = {
          HostName = "ai-dmurko.containers";
          ProxyJump = "cruncher";
          User = "dmurko";
        };
      };


      programs.zsh = {
        enable = true;
        autosuggestion.enable = true;
        enableCompletion = true;
        oh-my-zsh = {
          enable = true;
          theme = "robbyrussell";
          plugins = ["git" "sudo" "direnv"];
        };
        sessionVariables = {
          LC_ALL = "en_US.UTF-8";
          LANG = "en_US.UTF-8";
          EDITOR = "~/.editor";
          AGENT_BROWSER_IDLE_TIMEOUT_MS = "300000";

          # Enable a few neat OMZ features
          HYPHEN_INSENSITIVE = "true";
          COMPLETION_WAITING_DOTS = "true";

          # Disable generation of .pyc files
          # https://docs.python-guide.org/writing/gotchas/#disabling-bytecode-pyc-files
          PYTHONDONTWRITEBYTECODE = "0";
        };
        shellAliases = {
          cat = "bat";
          nixre = "sudo darwin-rebuild switch --flake ~/Work/dotfiles#Dejans-Air";
          nixcfg = "code ~/Work/dotfiles";
          # Root's GC doesn't see per-user profiles in ~/.local/state/nix/profiles:
          # drop their old generations first, then collect once.
          nixgc = "for p in ~/.local/state/nix/profiles/*(N); do [[ $p == *-link ]] || nix-env -p $p --delete-generations old; done; sudo nix-collect-garbage -d";
          nixdu = "du -shx /nix/store ";
          history = "atuin search -i";
        };
        history = {
          append = true;
          share = true;
        };
        initContent = ''
          eval "$(atuin init zsh --disable-up-arrow)"
          [[ -f ~/Work/dotfiles/.secrets.env ]] && source ~/Work/dotfiles/.secrets.env

          function edithosts {
              export EDITOR="code --wait"
              sudo -e /etc/hosts
              echo "* Successfully edited /etc/hosts"
              sudo dscacheutil -flushcache && echo "* Flushed local DNS cache"
          }   
        '';
      };

    programs.claude-code = {
        enable = true;
        package = claudeCode;

        # Get team MCPs from teamniteo/agents
        mcpServers = niteo-agents.lib.mcpServers pkgs // {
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
            args = [ "-y" "suganthan-gsc-mcp" ];
            env = {
              GSC_AUTH_MODE = "service_account";
              GSC_KEY_FILE = "\${GSC_KEY_FILE}";
              GSC_SITE_URL = "\${GSC_SITE_URL}";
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

          # Details MCP (remote, OAuth via /mcp).
          details = {
            type = "http";
            url = "https://api.details.so/mcp";
          };

          # Postale.io mailbox (IMAP/SMTP): our own stdlib-only server.
          # send_email always asks first, see managed settings below.
          postale = {
            command = "${pkgs.python3}/bin/python3";
            args = [ "${./pkgs/postale-mcp/server.py}" ];
            env = {
              POSTALE_USER = "\${POSTALE_USER}";
              POSTALE_PASSWORD = "\${POSTALE_PASSWORD}";
              POSTALE_NAME = "Dean C.";
            };
          };

          # Meta Ads MCP (Meta-hosted; OAuth via /mcp, Facebook Login for Business).
          # Every write tool asks first, see metaAdsWriteTools and managed settings.
          # https://developers.facebook.com/documentation/ads-commerce/ads-ai-connectors/ads-mcp-server/ads-mcp-server-get-started
          ads-facebook = {
            type = "http";
            url = "https://mcp.facebook.com/ads";
          };

          # FirstPromoter MCP (hosted; OAuth via /mcp). Read-only: every write
          # tool is denied, see firstPromoterWriteTools and managed settings.
          # https://docs.firstpromoter.com/mcp/overview
          firstpromoter = {
            type = "http";
            url = "https://mcp.firstpromoter.com";
          };

          # Google Ads MCP (AdLoop, runs locally; MIT). OAuth client from our own
          # Google Cloud project. Config, client and token live in the Marketing
          # Work folder's git-ignored .adloop/ (config.yaml points to the other two).
          # Pinned to a release older than the 7-day uv cooldown below. Changes
          # apply only through the tools in googleAdsWriteTools, which ask first.
          # https://github.com/kLOsk/adloop
          ads-google = {
            command = "${pkgs.uv}/bin/uvx";
            args = [ "adloop@0.41.2" ];
            env = {
              ADLOOP_TOOLSETS = "ads";
              ADLOOP_CONFIG = "/Users/dejanmurko/Work/Ops/marketeer/.adloop/config.yaml";
            };
          };

          # LinkedIn Ads MCP (liads-mcp-server, ours; MIT). OAuth client from our own
          # LinkedIn developer app. Config, client, token and audit log live in the
          # Marketing Work folder's git-ignored .liads/. Pinned to a commit; drafts by
          # default, budget caps in config.yaml. Changes apply only through the tool in
          # linkedinAdsWriteTools, which asks first.
          # https://github.com/teamniteo/liads-mcp-server
          ads-linkedin = {
            command = "${pkgs.uv}/bin/uvx";
            args = [
              "--from"
              "git+https://github.com/teamniteo/liads-mcp-server@b754705b3d8843a839cf67a380fed2c8099038aa"
              "liads-mcp-server"
            ];
            env = {
              LIADS_CONFIG = "/Users/dejanmurko/Work/Ops/marketeer/.liads/config.yaml";
            };
          };
        }
        # Paddle Billing MCP (Paddle's own, runs locally; Apache-2.0), one server
        # per account in paddleAccounts: paddle-wordform. Read tools
        # only; write tools also denied, see paddleWriteTools. Keys in .secrets.env
        # as PADDLE_<ACCOUNT>_API_KEY, created in Paddle with read permissions only.
        # Paddle Classic isn't supported. Pinned to a release older than the 7-day
        # npm cooldown below.
        # https://github.com/PaddleHQ/paddle-mcp-server
        // builtins.listToAttrs (map (a: {
          name = "paddle-${a}";
          value = {
            command = "${pkgs.nodejs}/bin/npx";
            args = [ "-y" "@paddle/paddle-mcp@0.1.6" "--tools=read-only" ];
            env = {
              PADDLE_API_KEY = "\${PADDLE_${pkgs.lib.toUpper a}_API_KEY}";
              PADDLE_ENVIRONMENT = "production";
            };
          };
        }) paddleAccounts);

        settings = {

          enabledPlugins = {
            "hakuto@hakuto" = true;

            # Auto-installed by Claude Code from the official marketplace.
            # Declared here so its auto-install doesn't rewrite settings.json.
            "skill-creator@claude-plugins-official" = true;
          };

          # NOTE: hooks, permission rules and the sandbox deliberately live in
          # managed-settings.json, not here. See `claudeHooks` at the top of
          # this flake for why.

          # Prevent `Co-Authored-By: Claude` commit footer
          includeCoAuthoredBy = false;

          # Prevent auto-starting Remote Control
          remoteControlAtStartup = false;

          # Claude Code writes these back into ~/.claude/settings.json itself.
          # Declaring them with the values it already wants means it has no
          # reason to rewrite the file and clobber everything else in it.
          theme = "dark";
          tui = "fullscreen";
        };

        # Personal CLAUDE.md content
        context = ''
          # About the User

          Dejan Murko (dmurko) - Co-Founder and Product Lead of Niteo, a bootstrapped SaaS studio founded in 2007, based in Europe. Co-Founder and Product Lead of Mayet, a bootstrapped company building software solutions for the biotech and pharma industry.

          - Believes great software should be self-explanatory. Prioritizes intuitive UI and accessibility over design sophistication.
          - Values consistency as a design principle. Reusable patterns, predictable behavior, no surprises.
          - Bootstrapped, not VC-funded - sustainable recurring revenue over growth-at-all-costs.
          - Open source advocate - prefers contributing to and using open source software.
          - Effectiveness over productivity - focus on impact, not hours.

          **GitHub:** github.com/dmurko - use the GitHub MCP to access private repos when needed.
          **Workstation:** github.com/dmurko/dotfiles - usually invokes Claude from his nix-darwin-powered MacBook defined in these dotfiles.


          ## Markdown

          Don't hard-wrap text in Markdown files. Write each paragraph and each list item as one line, however long; let the editor soft-wrap. Line breaks only where Markdown needs them (headings, list items, table rows, code blocks, blank lines between paragraphs). When editing a file that is already hard-wrapped, unwrap the parts you touch.


          ## Writing

          No editorial or patronizing commentary in anything you write: issues, PR descriptions and comments, docs, SOPs, commit messages. State the facts and the ask. Don't add sentences that judge, dramatize, or explain why the reader should care, e.g. "this is an audit finding waiting to happen".


          ## Git

          Never delete a remote branch, in any repository. When asked to delete a branch, delete only the local one.
        '';
      };

      # Don't show the "Last login" message for every new terminal.
      home.file.".hushlogin" = {
        text = "";
      };

      # Create config files in ~/
      home.file = {
        ".editor" = {
          executable = true;
          text = ''
            #!/bin/bash
            # https://github.com/microsoft/vscode/issues/68579#issuecomment-463039009
            code --wait "$@"
            open -a Terminal
          '';
        };

        # Supply-chain protection: refuse npm/Bun/PyPI/RubyGems packages
        # younger than 7 days, so freshly-published malicious versions get
        # caught before we install. pip key requires pip 26.1+; uv duration
        # syntax requires uv 0.9.17+; Bundler cooldown requires Bundler 4.0.13+.
        # Checked by Pareto Security's "Package Manager Release Age" check.
        ".npmrc".text = ''
          min-release-age=7
          minimum-release-age=10080
          save-exact=true
        '';
        ".bunfig.toml".text = ''
          [install]
          minimumReleaseAge = 604800
        '';
        ".config/uv/uv.toml".text = ''
          exclude-newer = "7 days"
        '';
        ".config/pip/pip.conf".text = ''
          [global]
          uploaded-prior-to = P7D
        '';
        ".bundle/config".text = ''
          ---
          BUNDLE_COOLDOWN: "7"
        '';
      };
      
    };
    configuration = { pkgs, ... }: {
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

      # Claude Code hooks, permission rules and the sandbox, deployed as
      # machine-wide managed settings. Root-owned and read-only to Claude Code,
      # so unlike ~/.claude/settings.json it cannot be clobbered when Claude
      # Code rewrites its own config, and project settings cannot override it.
      system.activationScripts.postActivation.text = ''
        echo "* Installing Claude Code managed settings" >&2
        mkdir -p "/Library/Application Support/ClaudeCode"
        install -m 0644 -o root -g wheel \
          ${pkgs.writeText "claude-managed-settings.json"
            (builtins.toJSON {
              hooks = claudeHooks;
              # Every email and every Meta, Google or LinkedIn Ads change needs approval,
              # whatever a project's settings allow.
              # home-manager ships mcpServers as a plugin, hence the prefix.
              # Sandboxed Bash runs without a prompt (autoAllowBashIfSandboxed),
              # so merges, force pushes and requests to the banking APIs need
              # these rules to stop for approval.
              permissions.ask = [
                "Bash(gh pr merge *)"
                "Bash(git push *--force*)"
                "Bash(git push * -f *)"
                "Bash(*b2b.revolut.com*)"
                "Bash(*xero.com*)"
              ] ++ [ "mcp__plugin_claude-code-home-manager_postale__send_email" ]
                ++ metaAdsWriteTools ++ googleAdsWriteTools ++ linkedinAdsWriteTools ++ customerIoWriteTools;
              # FirstPromoter and Paddle are read-only. Remote branches are never
              # deleted.
              permissions.deny = [
                "Bash(git push *--delete*)"
                "Bash(git push * -d *)"
                "Bash(gh api *DELETE*)"
                "Bash(gh repo delete*)"
              ] ++ firstPromoterWriteTools ++ paddleWriteTools;

              # Claude works in ~/Work and nowhere else. ~/Work is a working
              # directory in every session, and the file tools (Read, Edit,
              # Write, Grep, Glob) refuse anything outside the working
              # directories, in every permission mode. A deny rule can't do
              # this: deny beats allow, so denying ~/** would block ~/Work too.
              # Claude Code still reads what it needs under ~/.claude (skills,
              # plugins, CLAUDE.md). /nix/store is read-only and holds the
              # home-manager plugins, whose skills read their own reference
              # files. https://code.claude.com/docs/en/permissions
              permissions.additionalDirectories = [ "/Users/dejanmurko/Work" "/nix/store" ];
              permissions.blockReadsOutsideWorkingDirectories = true;
              permissions.blockWritesOutsideWorkingDirectories = true;

              # The file-tool blocks don't reach Bash; the sandbox does. With it
              # on, the read block also keeps sandboxed commands out of the home
              # folder except the working directories, the temp folder and
              # ~/.claude. The lists below are what git, gh, passlet, nix,
              # direnv, uv, pip, npm, bun and wrangler need; add a line when a
              # tool is refused. https://code.claude.com/docs/en/sandboxing
              sandbox = {
                enabled = true;
                failIfUnavailable = true;

                # No escape hatch: in auto mode the classifier, not a person,
                # would approve a command asking to run outside the sandbox.
                allowUnsandboxedCommands = false;

                # Sandboxed commands run without a prompt, as before.
                autoAllowBashIfSandboxed = true;

                filesystem = {
                  allowRead = [
                    "~/.gitconfig" "~/.config/git" "~/.config/direnv"
                    # Package manager configs with the 7-day release cooldown
                    "~/.npmrc" "~/.bunfig.toml" "~/.config/uv" "~/.config/pip" "~/.bundle"
                  ];
                  allowWrite = [
                    "~/.config/gh"
                    "~/.cache/nix"
                    "~/.cache/uv" "~/.local/share/uv"
                    "~/.local/share/direnv"
                    "~/.npm" "~/.bun"
                    "~/Library/Preferences/.wrangler"
                  ];
                };

                network = {
                  # The nix daemon, and Passlet, which hands out GitHub
                  # credentials. SSH is not available in the sandbox: GitHub
                  # fetches and pushes go over HTTPS through Passlet.
                  allowUnixSockets = [
                    "/nix/var/nix/daemon-socket/socket"
                    "/Users/dejanmurko/.local/share/passlet/passlet.sock"
                  ];

                  # Sandboxed commands reach only these hosts; in auto mode any
                  # other host is refused rather than prompted.
                  allowedDomains = [
                    "github.com"
                    "api.github.com"
                    "codeload.github.com"
                    "*.githubusercontent.com"
                    "pypi.org"
                    "files.pythonhosted.org"
                    "registry.npmjs.org"
                    "cache.nixos.org"
                    # wrangler and the PageSpeed Insights API (hakuto)
                    "api.cloudflare.com"
                    "dash.cloudflare.com"
                    "www.googleapis.com"
                    "b2b.revolut.com"
                    "api.xero.com"
                    "identity.xero.com"
                  ];
                };
              };
            })} \
          "/Library/Application Support/ClaudeCode/managed-settings.json"
      '';

      # make sure firewall is up & running
      networking.applicationFirewall.enable = true;
      networking.applicationFirewall.enableStealthMode = true;

        # Personalization
        system.primaryUser = "dejanmurko";
        networking.hostName = "Dejans-Air";
        system.defaults.dock.autohide = true;
        system.defaults.dock.orientation = "left";
        system.defaults.dock.tilesize = 40;
        system.defaults.finder._FXShowPosixPathInTitle = false;
        system.defaults.finder.AppleShowAllExtensions = true;
        system.defaults.finder.AppleShowAllFiles = false;
        system.defaults.finder.ShowPathbar = true;
        system.defaults.finder.ShowStatusBar = true;
        system.defaults.finder.FXPreferredViewStyle = "clmv";
        system.defaults.loginwindow.GuestEnabled = false;
        system.defaults.finder.FXDefaultSearchScope = "SCcf"; # search current folder by default
        system.defaults.NSGlobalDomain.AppleShowScrollBars = "WhenScrolling";
        system.defaults.NSGlobalDomain.AppleScrollerPagingBehavior = true;
        system.defaults.finder.FXEnableExtensionChangeWarning = false;
        system.defaults.NSGlobalDomain.InitialKeyRepeat = 15;
        system.defaults.NSGlobalDomain.KeyRepeat = 2;
        system.defaults.NSGlobalDomain.AppleKeyboardUIMode = 3;
        system.defaults.NSGlobalDomain.NSNavPanelExpandedStateForSaveMode = true;
        system.defaults.NSGlobalDomain.NSNavPanelExpandedStateForSaveMode2 = true;
        system.defaults.NSGlobalDomain.NSTableViewDefaultSizeMode = 2;
        system.defaults.NSGlobalDomain.PMPrintingExpandedStateForPrint = true;
        system.defaults.NSGlobalDomain.PMPrintingExpandedStateForPrint2 = true;
        system.defaults.trackpad.FirstClickThreshold = 0;
        system.defaults.trackpad.SecondClickThreshold = 0;
        system.keyboard.enableKeyMapping = true;
        system.keyboard.nonUS.remapTilde = true;
        system.defaults.screencapture.disable-shadow = false;
        system.defaults.screensaver.askForPasswordDelay = 1;

      # Use nix from pinned nixpkgs
      nix.settings.trusted-users = [ "@admin dejanmurko" ];
      nix.package = pkgs.nix;

      # Using flakes instead of channels
      nix.settings.nix-path = ["nixpkgs=flake:nixpkgs"];
      nix.channel.enable = false;

      # Allow licensed binaries
      nixpkgs.config.allowUnfree = true;

      # Enable CGO for direnv (required for -linkmode=external)
      nixpkgs.overlays = [
        (_final: prev: {
          direnv = prev.direnv.overrideAttrs (old: {
            env = (old.env or { }) // {
              CGO_ENABLED = 1;
            };
            doCheck = false;
          });
        })
      ];

      # Save disk space
      nix.optimise.automatic = true;

      # Longer log output on errors
      nix.settings.log-lines = 25;

      # Necessary for using flakes on this system.
      nix.settings.experimental-features = "nix-command flakes";

      # Configure Cachix
      nix.settings.substituters = [
        "https://cache.nixos.org"
        "https://devenv.cachix.org"
        "https://niteo.cachix.org"
      ];
      nix.settings.trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        "niteo.cachix.org-1:GUFNjJDCE199FDtgkG3ECLrAInFZEDJW2jq2BUQBFYY="
      ];

      # set netrc for automatic login processes (e.g. for cachix)
      nix.settings.netrc-file = "/Users/dejanmurko/.config/nix/netrc";

      # Set Git commit hash for darwin-version.
      system.configurationRevision = self.rev or self.dirtyRev or null;

      # Used for backwards compatibility, please read the changelog before changing.
      # $ darwin-rebuild changelog
      system.stateVersion = 6;

      # The platform the configuration will be used on.
      nixpkgs.hostPlatform = "aarch64-darwin";
    };
  in
  {
    # Build darwin flake using:
    # $ darwin-rebuild build --flake .#Dejans-Air
    darwinConfigurations."Dejans-Air" = nix-darwin.lib.darwinSystem {
      modules = [
        configuration
        home-manager.darwinModules.home-manager  {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.users.dejanmurko = homeconfig;
            home-manager.backupFileExtension = ".backup";
            home-manager.extraSpecialArgs = {
              inherit niteo-agents llm-agents;
            };
        }
      ];
    };

    # Expose the package set, including overlays, for convenience.
    darwinPackages = self.darwinConfigurations."Dejans-Air".pkgs;

    # Support using parts of the config elsewhere
    homeconfig = homeconfig;
  };
}
