# zsh, oh-my-zsh, Powerlevel10k, and the shell aliases.
{ pkgs, ... }:
{
  home.file.".p10k.zsh".source = ../../files/zsh/p10k.zsh;

  programs.fzf = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.zsh = {
    enable = true;

    localVariables = {
      ZSH_DISABLE_COMPFIX = "true";
    };

    shellAliases = {
      # --- Files & editor ---------------------------------------------------
      la = "ls -la";
      ll = "ls -l";
      v = "nvim";

      # --- NixOS ------------------------------------------------------------
      # Quick garbage collection
      gc = "nix-collect-garbage -d && sudo nix-collect-garbage -d";

      # Rebuild only the `piano` command from midi.nix and restart the synth.
      piano-update = "nix-build -E 'let pkgs = import <nixpkgs> {}; in builtins.head (import ~/Projects/.dotfiles/.config/home-manager/modules/hardware/midi.nix { inherit pkgs; }).home.packages' --out-link ~/.cache/piano-dev && ~/.cache/piano-dev/bin/piano stop && ~/.cache/piano-dev/bin/piano start";

      # --- System history (atop) --------------------------------------------
      # atopsar summaries read today's log automatically.
      atop-mem = "atopsar -m"; # memory + swap over time
      atop-swap = "atopsar -s"; # swap pressure
      atop-cpu = "atopsar -c"; # cpu utilisation
      atop-procs = "atopsar -G"; # top memory-consuming processes
      atop-cpuprocs = "atopsar -p"; # top cpu-consuming processes
      # Interactive replay. Inside atop: t/T step through samples, m sorts by
      # memory, c shows full command lines, q quits. For any other day:
      #   atop -r /var/log/atop/atop_20260807 -b 15:10
      atop-today = "atop -r /var/log/atop/atop_$(date +%Y%m%d)";
      atop-yday = "atop -r /var/log/atop/atop_$(date -d yesterday +%Y%m%d)";
      # What the kernel or earlyoom killed this boot
      oom-log = "journalctl -b | grep -iE 'oom|killed process|earlyoom'";

      # --- Audio ------------------------------------------------------------
      # Change default sink
      audio-headset = "audio-to alsa_output.usb-Logitech_G535_Wireless_Gaming_Headset-00.analog-stereo";
      audio-hdmi = "audio-to alsa_output.pci-0000_03_00.1.hdmi-stereo-extra1";
      audio-combine = "audio-to combine-sink";

      caffeinate = "systemd-inhibit --what=idle:sleep:handle-lid-switch --why='coding-through-the-phone' sleep infinity";

      # --- Ollama -------------------------------------------------------------
      # Stop frees the RAM/VRAM the loaded model holds; it does not auto-restart
      # until next boot or until you run ollama-start again.
      ollama-start = "sudo systemctl start ollama";
      ollama-stop = "sudo systemctl stop ollama";
      ollama-status = "systemctl status ollama";

      # --- laya ---------------------------------------------------------------
      # laya has no `enable`d-at-boot service (nixos/modules/services/laya.nix) --
      # start/stop are the daily toggle, same shape as ollama's. `laya-setup` is
      # for the first run (or after clearing its caches): it also does uv's
      # dependency resolution + HF model download, which can take a while, so it
      # blocks and polls /health instead of returning immediately like laya-start.
      laya-start = "sudo systemctl start laya";
      laya-stop = "sudo systemctl stop laya";
      laya-status = "systemctl status laya";
      laya-setup = "sudo systemctl start laya && echo -n 'waiting for laya to finish loading' && until curl -fs http://127.0.0.1:11436/health >/dev/null 2>&1; do echo -n '.'; sleep 2; done && echo ' ready on :11436'";

      # --- Firefox MCP (mozilla/firefox-devtools-mcp, mcp.nix) ------------------
      # Opens your NORMAL Firefox profile (not a dedicated one) with Marionette
      # and remote debugging on, so the MCP server can attach to it via
      # --connect-existing instead of launching a separate browser. Upstream
      # warns Marionette sets navigator.webdriver=true and can trip
      # Cloudflare/Akamai-style bot detection while it's on -- close this
      # Firefox and reopen normally when you're done driving it with an agent.
      firefox-mcp = "firefox -marionette -remote-debugging-port &";

    };

    autosuggestion.enable = true;
    enableCompletion = true;
    syntaxHighlighting.enable = true;

    # Merged into one initContent block, rather than split across
    # initContent/initExtra, because both options are deprecated-adjacent
    # (initExtra) or module-position-sensitive (initContent's merge order
    # with other modules' contributions), and a single string removes any
    # ambiguity about relative ordering.
    initContent = ''
      [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

      # gpg-agent picks the tty for pinentry-curses from GPG_TTY. Without
      # this, a shell started inside a nested terminal (neovim's
      # :terminal, tmux) keeps a stale tty from the parent shell, and any
      # gpg call (directly, or via `pass` below) hangs or corrupts that
      # other terminal instead of prompting where you can see it.
      export GPG_TTY="$(tty)"
      ${pkgs.gnupg}/bin/gpg-connect-agent updatestartuptty /bye >/dev/null 2>&1

      # --- Antigravity CLI (agy): API-key auth, no interactive login -------
      #
      # Loaded lazily, on first use of a tool that needs it, NOT at shell
      # startup: `pass show` decrypts through gpg-agent, and after a reboot
      # the agent is cold so pinentry-curses prompts for the passphrase.
      # Doing that inside zshrc (under p10k instant prompt, in every new
      # wezterm pane/herdr/neomutt child shell) leaves the shell hung on an
      # invisible prompt.
      # No leading underscore: Claude Code's shell snapshot drops such functions.
      load-gemini-key() {
        [[ -n "$GEMINI_API_KEY" ]] && return 0
        export GEMINI_API_KEY="$(${pkgs.pass}/bin/pass show gemini 2>/dev/null)"
        # opencode's Google provider (ai-sdk) reads a different variable name
        # for the same key -- without this, opencode's google/* models fail
        # with AI_LoadAPIKeyError even though agy authenticates fine.
        export GOOGLE_GENERATIVE_AI_API_KEY="$GEMINI_API_KEY"
      }
      # claude is wrapped too: its hooks/subagents (agy-shunt, bulk-read)
      # inherit the key from the shell that launched it.
      for _cmd in agy opencode claude bulk-read code-write; do
        eval "$_cmd() { load-gemini-key; command $_cmd \"\$@\"; }"
      done
      unset _cmd

      # Reports the token-cost proxy logged by the mnemon/engram Claude Code
      # hooks (user_prompt.sh, stop.sh, mem_metrics.sh -- see
      # ~/.claude/hooks/mnemon/). Each hook invocation appends one
      # "timestamp\tevent\tbytes" line to ~/.mnemon/metrics.log; bytes/4 is a
      # rough token estimate, not an exact count from the model's tokenizer.
      mnemon-metrics() {
        local log="$HOME/.mnemon/metrics.log"
        if [[ ! -f "$log" ]]; then
          echo "No metrics logged yet: $log"
          return 1
        fi
        echo "mnemon/engram token-cost proxy (bytes; ~tokens = bytes/4) -- $log"
        echo ""
        awk -F'\t' '
          { calls[$2]++; bytes[$2]+=$3 }
          END {
            printf "%-40s %8s %12s %12s\n", "event", "calls", "bytes", "~tokens"
            for (k in calls) printf "%-40s %8d %12d %12d\n", k, calls[k], bytes[k], bytes[k]/4
          }
        ' "$log" | sort -k1,1
      }

      audio-to() {
        pactl set-default-sink "$1"
        for i in $(pactl list short sink-inputs | cut -f1); do
          pactl move-sink-input "$i" "$1" 2>/dev/null
        done
      }

      # Mirror the local config into /etc/nixos (deleting files removed from
      # the repo, unlike a plain `cp`), then rebuild. home-manager's
      # backupFileExtension = "backup" (nixos/modules/core/user.nix) renames a
      # pre-existing real file to "<path>.backup" instead of failing
      # activation when it collides with a Nix-managed one -- diff each one
      # created this run against what's live now, so we can decide whether to
      # fold the on-disk change into the repo's .nix source before discarding it.
      update() {
        local marker
        marker="$(mktemp)"

        # nixos/ has no top-level configuration.nix (each host's lives under
        # hosts/<name>/) so --delete wipes any hand-placed /etc/nixos/configuration.nix
        # -- point nixos-rebuild at the right host file explicitly instead of
        # relying on its default nixos-config search path.
        local host_dir
        case "$(hostname)" in
          carmenere) host_dir=desktop ;;
          nixos) host_dir=laptop ;;
          *)
            echo "update: unrecognized hostname '$(hostname)' -- add it to the case in zsh.nix" >&2
            return 1
            ;;
        esac

        sudo rsync -a --delete ~/Projects/.dotfiles/nixos/ /etc/nixos/ \
          && sudo nixos-rebuild switch -I nixos-config="/etc/nixos/hosts/''${host_dir}/configuration.nix"
        local rc=$?

        local found=0
        local root maxd f target
        for root in "$HOME" "$HOME/.config" "$HOME/.local/share"; do
          [[ -d "$root" ]] || continue
          if [[ "$root" == "$HOME" ]]; then maxd=1; else maxd=8; fi
          while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            found=1
            target="''${f%.backup}"
            echo ""
            echo ">>> $target  (backup: $f)"
            if [[ -e "$target" ]]; then
              diff -u "$f" "$target" | delta --paging=never
            else
              echo "  (no longer present at $target)"
            fi
          done < <(find "$root" -maxdepth "$maxd" -type f -name '*.backup' -newer "$marker" 2>/dev/null)
        done
        rm -f "$marker"

        if [[ "$found" == 1 ]]; then
          echo ""
          echo "Review the diffs above, fold anything worth keeping into the repo's .nix source, then rm the .backup files you no longer need."
        fi

        return $rc
      }

      if [[ -r "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh" ]]; then
        source "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh"
      fi
    '';

    oh-my-zsh = {
      enable = true;

      plugins = [
        "git"
        "z"
        "copyfile"
        "history"
        "dirhistory"
      ];

      theme = "";
    };

    plugins = [
      {
        name = "powerlevel10k";
        src = pkgs.zsh-powerlevel10k;
        file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
      }
      {
        name = "zsh-completions";
        src = pkgs.fetchFromGitHub {
          owner = "zsh-users";
          repo = "zsh-completions";
          rev = "0.35.0";
          hash = "sha256-GFHlZjIHUWwyeVoCpszgn4AmLPSSE8UVNfRmisnhkpg=";
        };
      }
      {
        name = "zsh-syntax-highlighting";
        src = pkgs.fetchFromGitHub {
          owner = "zsh-users";
          repo = "zsh-syntax-highlighting";
          rev = "0.8.0";
          hash = "sha256-iJdWopZwHpSyYl5/FQXEW7gl/SrKaYDEtTH9cGP7iPo=";
        };
      }
    ];
  };
}
