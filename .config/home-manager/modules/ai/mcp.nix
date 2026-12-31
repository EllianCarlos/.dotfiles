{ pkgs, ... }:
let
  lib = pkgs.lib;
  secretsEnvFile = /home/elliancarlos/.secrets/.env;
  pins = import ../../pins.nix;
  custom = import ../../pkgs { inherit pkgs; };
  mcp-services-nix = import (fetchTarball "https://github.com/${pins.mcp-servers-nix.owner}/${pins.mcp-servers-nix.repo}/archive/${pins.mcp-servers-nix.rev}.tar.gz") { inherit pkgs; };

  # One fastmcp 3.4.7 test fails in nixpkgs (test_storage_data_structure) and
  # takes mcp-nixos down with it. Drop this once upstream builds again.
  mcpNixos = pkgs.mcp-nixos.override {
    python3Packages = pkgs.python3Packages.overrideScope (
      _: prev: {
        fastmcp = prev.fastmcp.overridePythonAttrs (old: {
          disabledTests = (old.disabledTests or [ ]) ++ [ "test_storage_data_structure" ];
        });
      }
    );
  };

  # Claude Code spawns MCP servers with a stripped env, not a login shell's
  # PATH -- so "$PATH" here can be empty, and npx also shells out to `sh`
  # internally. Without /usr/bin:/bin explicitly present, that spawn fails
  # with "npm error enoent spawn sh ENOENT" (verified by replicating Claude
  # Code's env -i launch locally). Prepending is not enough; /usr/bin:/bin
  # must be included outright.
  nodePathEnv = "export PATH=${pkgs.nodejs}/bin:/usr/bin:/bin:$PATH";

  # Generic wrapper: exec `exe args...` after running some setup shell
  # snippets first (env exports, secret loading). Used for every
  # settings.servers entry below so each gets exactly the env it needs
  # without polluting the others.
  mkWrapper =
    { name
    , exe
    , args ? [ ]
    , extraEnv ? [ ]
    , withSecrets ? false
    , secretKeys ? [ ]
    ,
    }:
    pkgs.writeShellScriptBin name ''
      ${lib.concatStringsSep "\n" extraEnv}
      ${lib.optionalString (secretKeys != [ ]) ''
        export $(${lib.getExe' pkgs.coreutils "cat"} ${lib.escapeShellArg secretsEnvFile} | ${lib.getExe pkgs.gnugrep} -E ${lib.escapeShellArg "^(${lib.concatStringsSep "|" secretKeys})="} | ${lib.getExe' pkgs.findutils "xargs"} -d '\n')
      ''}
      ${lib.optionalString withSecrets ''
        export $(${lib.getExe' pkgs.coreutils "cat"} ${lib.escapeShellArg secretsEnvFile} | ${lib.getExe pkgs.gnugrep} -v '^#' | ${lib.getExe' pkgs.findutils "xargs"} -d '\n')
      ''}
      exec ${lib.escapeShellArg exe} ${lib.escapeShellArgs args} "$@"
    '';

  # Shared registry-backed servers -- identical shape (command/args/env) for
  # every client, since these are all local stdio processes. Reused verbatim
  # for both Claude Code and Gemini CLI.
  sharedPrograms = {
    context7.enable = true;
    # --extension attaches to the user's real Chrome/Edge via the
    # Playwright MCP browser extension, instead of launching a separate
    # headless Chromium. Requires the extension to be installed.
    playwright = {
      enable = true;
      args = [ "--extension" ];
    };
    github = {
      enable = true;
      # Never hardcode the token in env/settings.json -- /nix/store is world-readable.
      # This file is read live off disk at launch, never copied into the store.
      envFile = /home/elliancarlos/.secrets/.env;
    };
  };

  # Hand-defined stdio servers -- also identical shape across clients.
  stdioServers = {
    # Native (Go/Rust) replacements for the Python reference servers, which
    # break on nixpkgs python mcp 2.x. Server names are kept so client
    # configs and permissions (mcp__git__*, ...) still match.
    # stubbedev/nix-mcp vanished upstream (404, 2026-12); nixpkgs mcp-nixos
    # 3.x (fastmcp 3) no longer has the python mcp 2.x breakage.
    nixos = {
      command = "${mcpNixos}/bin/mcp-nixos";
    };
    fetch = {
      command = "${custom.fetchkit}/bin/fetchkit";
      args = [ "mcp" ];
    };
    git = {
      command = "${custom.mcp-git}/bin/mcp-git";
    };
    time = {
      command = "${custom.mcp-time}/bin/mcp-time";
    };
    # filesystem/sequential-thinking -- run via npx against the published,
    # pre-built npm packages instead of `programs.filesystem` /
    # `programs.sequential-thinking` (mcp-servers-nix's own nix-built
    # packages): those compile from source through generic-ts.nix, whose
    # `npmWorkspace = "src/<name>"` doesn't pull in the reference-servers
    # monorepo's root @types/node devDependency that each workspace's
    # tsconfig relies on for ambient `process` types -- build fails with
    # "Cannot find name 'process'" at tsc. Broken at every mcp-servers-nix
    # commit through the pinned reference-servers version (2026.7.10,
    # unchanged upstream since Jul 25). The npm packages ship compiled
    # dist/, so there's no tsc step to hit the bug. Revert to
    # `programs.<name>.enable` once upstream fixes generic-ts.nix's
    # workspace devDependency handling.
    filesystem = {
      command =
        "${mkWrapper {
          name = "filesystem-mcp-wrapped";
          extraEnv = [ nodePathEnv ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "@modelcontextprotocol/server-filesystem" "/home/elliancarlos/Projects" ];
        }}/bin/filesystem-mcp-wrapped";
    };
    "sequential-thinking" = {
      command =
        "${mkWrapper {
          name = "sequential-thinking-mcp-wrapped";
          extraEnv = [ nodePathEnv ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "@modelcontextprotocol/server-sequential-thinking" ];
        }}/bin/sequential-thinking-mcp-wrapped";
    };
    # agent-rag-mcp -- local hybrid RAG over ~/rag/corpus (ChromaDB + Ollama
    # qwen3-embedding). The rag-mcp launcher (pkgs/rag-mcp.nix) cds into ~/rag
    # so the server finds its config.yaml, then execs `uvx agent-rag-mcp`.
    # Same launcher is reused for Hermes and OpenCode so all three share one index.
    rag = {
      command = "${custom.rag-mcp}/bin/rag-mcp";
    };
    # engram -- per-project working memory (SQLite + FTS5) over MCP stdio.
    # Complements mnemon (global CLI knowledge, cross-project); engram is
    # scoped to the current repo via cwd/.engram/config.json detection.
    # `--tools=agent` exposes the curated agent-facing tool set (mem_save,
    # mem_search, mem_context, mem_session_summary, ...). Absolute store path
    # so it resolves regardless of the stripped env Claude Code launches with.
    engram = {
      command = "${custom.engram}/bin/engram";
      args = [ "mcp" "--tools=agent" ];
    };
    obsidian-mestrado = {
      command =
        "${mkWrapper {
          name = "obsidian-mestrado-wrapped";
          extraEnv = [ nodePathEnv "export SEEKSTONE_VAULT=${lib.escapeShellArg "/home/elliancarlos/Projects/mestrado-space/mestrado"}" ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "seekstone" ];
        }}/bin/obsidian-mestrado-wrapped";
    };
    obsidian-second-brain = {
      command =
        "${mkWrapper {
          name = "obsidian-second-brain-wrapped";
          extraEnv = [ nodePathEnv "export SEEKSTONE_VAULT=${lib.escapeShellArg "/home/elliancarlos/Projects/second-brain"}" ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "seekstone" ];
        }}/bin/obsidian-second-brain-wrapped";
    };
    super-productivity = {
      command =
        "${mkWrapper {
          name = "supper-productivity-wrapped";
          extraEnv = [ nodePathEnv ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "super-productivity-mcp" ];
        }}/bin/supper-productivity-wrapped";
    };
    exa = {
      command =
        "${mkWrapper {
          name = "exa-mcp-wrapped";
          extraEnv = [ nodePathEnv ];
          # Needs EXA_API_KEY from dashboard.exa.ai/api-keys in the secrets
          # file; only that key is exported, not the whole file.
          secretKeys = [ "EXA_API_KEY" ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "exa-mcp-server" ];
        }}/bin/exa-mcp-wrapped";
    };
    # firefox -- attaches to the user's own already-running Firefox (their
    # real profile, cookies, logins) over WebDriver Marionette/BiDi, the same
    # "drive my actual browser" role playwright's `--extension` flag plays
    # for Chrome/Edge above (Firefox has no equivalent extension-attach mode,
    # hence this separate server). --connect-existing skips launching a
    # fresh Firefox and instead expects one already listening on
    # --marionette-port (2828, mozilla/firefox-devtools-mcp's own default);
    # Firefox itself must be started with `-marionette
    # -remote-debugging-port` for that port to be open (see the `firefox-mcp`
    # shell alias in zsh.nix). Deliberately run against the user's normal
    # profile per their own request, not a dedicated one -- upstream's docs
    # warn this sets navigator.webdriver=true and can trip bot detection
    # (Cloudflare/Akamai) while Marionette is enabled.
    firefox = {
      command =
        "${mkWrapper {
          name = "firefox-mcp-wrapped";
          extraEnv = [ nodePathEnv ];
          exe = "${pkgs.nodejs}/bin/npx";
          args = [ "-y" "@mozilla/firefox-devtools-mcp" "--connect-existing" "--marionette-port" "2828" ];
        }}/bin/firefox-mcp-wrapped";
    };
    browser-control = {
      command =
        "${mkWrapper {
          name = "browser-control-mcp-wrapped";
          withSecrets = true;
          exe = "${custom.browser-control-mcp}/bin/browser-control-mcp";
        }}/bin/browser-control-mcp-wrapped";
    };
  };

  # Remote HTTP servers -- shape differs per client. Claude Code wants
  # `type = "http"; url = ...`. Antigravity CLI wants `serverUrl = ...`
  # instead, with no `type` field (https://antigravity.google/docs/cli/mcp/).
  httpServerUrls = {
    cockroachdb-cloud = "https://cockroachlabs.cloud/mcp";
    # OAuth-based: connecting triggers a consent screen to authorize
    # read/write/send access, no static token needed here.
    # https://www.fastmail.com/blog/an-mcp-server-for-fastmail/
    fastmail = "https://api.fastmail.com/mcp";
  };
  httpServersFor = flavor:
    lib.mapAttrs
      (_: url:
        if flavor == "antigravity"
        then { serverUrl = url; }
        else { type = "http"; inherit url; })
      httpServerUrls;

  # Claude Code servers enabled out of the box. Every other server stays
  # defined but is listed in claudeDisabled, which claude-code.nix seeds into
  # each project's disabledMcpServers so it is toggled on via /mcp.
  claudeDefaultOn = [ "engram" "context7" "nixos" ];
  claudeDisabled = lib.subtractLists claudeDefaultOn (
    builtins.attrNames sharedPrograms
    ++ builtins.attrNames stdioServers
    ++ builtins.attrNames httpServerUrls
  );

  mkClientConfig = flavor: extraSettings:
    mcp-services-nix.lib.mkConfig pkgs {
      # mcp-servers-nix has no "antigravity" flavor, but "claude-code"
      # already emits the same bare `{ mcpServers = {...} }` shape
      # Antigravity CLI's mcp_config.json expects, so it's reused for both
      # -- only the HTTP server shapes above actually differ per client.
      flavor = "claude-code";
      programs = sharedPrograms;
      settings.servers = stdioServers // (httpServersFor flavor) // extraSettings;
    };
in
{
  claude = mkClientConfig "claude" { };
  antigravity = mkClientConfig "antigravity" { };
  inherit claudeDisabled;
}
