# Codex CLI (OpenAI) configuration -- the counterpart of Claude Code's auto mode.
#
# Claude's `defaultMode = "auto"` (permissions.nix) lets a classifier review
# actions instead of prompting. Codex's equivalent is:
#   approval_policy    = "on-request"   -- sandboxed commands run freely, anything
#                                          that needs to escape the sandbox is an
#                                          approval request...
#   approvals_reviewer = "auto_review"  -- ...routed to Codex's automatic reviewer
#                                          ("Approve for me") rather than to you.
#   sandbox_mode       = "workspace-write"
#
# ~/.codex/config.toml is also written by Codex itself (project trust, TUI
# state), so it can't be a read-only home-manager symlink. These three keys are
# merged in on activation and everything else on disk is kept.
#
# Deny rules: Codex exec-policy rules match command prefixes only, so just the
# command-shaped denies from permissions.nix (`pass`, `gpg`) carry over. The
# path-based Read/Grep/.env/~/.ssh denies have no Codex equivalent.
{ config, pkgs, ... }:
{
  home.activation.codexConfig = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.codex"
    [ -f "$HOME/.codex/config.toml" ] || : > "$HOME/.codex/config.toml"

    ${pkgs.yq-go}/bin/yq -p toml -o toml \
      '.approval_policy = "on-request"
       | .approvals_reviewer = "auto_review"
       | .sandbox_mode = "workspace-write"' \
      "$HOME/.codex/config.toml" > "$HOME/.codex/config.toml.tmp" \
      && mv "$HOME/.codex/config.toml.tmp" "$HOME/.codex/config.toml"
  '';

  # Own file under rules/ so it never collides with default.rules, where Codex
  # persists approvals you grant interactively.
  home.file.".codex/rules/nix-managed.rules".text = ''
    prefix_rule(
        pattern = ["pass"],
        decision = "forbidden",
        justification = "Password store is off limits to agents.",
    )
    prefix_rule(
        pattern = ["gpg"],
        decision = "forbidden",
        justification = "GPG keys are off limits to agents.",
    )
  '';
}
