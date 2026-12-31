{ pkgs, ... }:
let
  pins = import ../../pins.nix;
  mattpocockSrc = builtins.fetchTarball "https://github.com/${pins.mattpocock-skills.owner}/${pins.mattpocock-skills.repo}/archive/${pins.mattpocock-skills.rev}.tar.gz";
  mattpocockPersonalSrc = builtins.fetchTarball "https://github.com/${pins.mattpocock-skills-personal.owner}/${pins.mattpocock-skills-personal.repo}/archive/${pins.mattpocock-skills-personal.rev}.tar.gz";
  watermarks-remover = builtins.fetchTarball "https://github.com/${pins.watermarks-remover.owner}/${pins.watermarks-remover.repo}/archive/${pins.watermarks-remover.rev}.tar.gz";
  academic-research-skills = builtins.fetchTarball "https://github.com/${pins.academic-research-skills.owner}/${pins.academic-research-skills.repo}/archive/${pins.academic-research-skills.rev}.tar.gz";
in
{
  # Claude Code's skills-dir loader only looks for SKILL.md directly inside
  # ~/.claude/skills/<name>/, or one level inside <name>/*/  -- it does NOT
  # recurse further. idPrefix (grouping skills under a source-name directory)
  # combined with a source that already nests skills under its own category
  # folders (mattpocock's skills/<category>/<skill>/SKILL.md) produces a
  # third nesting level that the loader never reaches, so those skills never
  # show up. Fix: no idPrefix anywhere, and each mattpocock category pointed
  # at directly via `subdir` so every skill lands as its own flat top-level
  # ~/.claude/skills/<skill-name>/SKILL.md -- structurally identical to how
  # the working `mnemon` skill (modules/ai/claude-code.nix's home.file entry)
  # is laid out.
  programs.agent-skills = {
    enable = true;

    sources = {
      loop-engineering = {
        path = builtins.fetchTarball "https://github.com/${pins.loop-engineering.owner}/${pins.loop-engineering.repo}/archive/${pins.loop-engineering.rev}.tar.gz";
        subdir = "skills";
      };
      # Only stable categories -- "deprecated" and "in-progress" are simply
      # never pointed at, rather than filtered out after the fact.
      mattpocock-engineering = {
        path = mattpocockSrc;
        subdir = "skills/engineering";
      };
      mattpocock-personal = {
        path = mattpocockPersonalSrc;
        subdir = "skills/personal";
      };
      mattpocock-productivity = {
        path = mattpocockSrc;
        subdir = "skills/productivity";
      };
      mattpocock-misc = {
        path = mattpocockSrc;
        subdir = "skills/misc";
      };
      # Cursor's pstack skills. Its `tdd` and `teach` collide with
      # mattpocock's (flat namespace), so they are excluded via nameRegex (POSIX
      # ERE has no negative lookahead: match every name except exactly those).
      cursor-pstack = {
        path = builtins.fetchTarball "https://github.com/${pins.cursor-pstack.owner}/${pins.cursor-pstack.repo}/archive/${pins.cursor-pstack.rev}.tar.gz";
        subdir = "pstack/skills";
        filter.nameRegex = "([^t].*|t|t[^de].*|td|td[^d].*|tdd.+|te|te[^a].*|tea|tea[^c].*|teac|teac[^h].*|teach.+)";
      };
      remove-ai-marks = {
        path = watermarks-remover;
        subdir = "skills/remove-ai-marks";
      };
      # Skill dirs (academic-paper, academic-paper-reviewer, academic-pipeline,
      # deep-research) sit directly at repo root -- default subdir "." finds
      # them via agent-skills-nix's recursive SKILL.md scan.
      academic-research-skills = {
        path = academic-research-skills;
      };
      # Hand-written skills kept in this repo (files/claude/skills/<name>/SKILL.md),
      # e.g. get-bank-files, created in claude.ai and vendored here.
      local = {
        path = ../../files/claude/skills;
      };
    };

    skills.enableAll = true;

    targets.claude.enable = true;
    # Same skill set for Codex and agy (~/.gemini/config/skills, next to the
    # mcp_config.json antigravity.nix manages). Codex uses the `agents` target
    # (~/.agents/skills, its current user-skills dir) rather than `codex`
    # (~/.codex/skills, deprecated): Codex keeps its own bundled skills in
    # ~/.codex/skills/.system, and agent-skills refuses to sync into a
    # non-empty dir that has no .agent-skills-managed.json marker.
    targets.agents.enable = true;
    targets.antigravity.enable = true;

    # Default is only ["/.system"] -- setting this option replaces rather
    # than merges the module's default, so both must be listed explicitly.
    # "/mnemon", "/nixapply", and "/laya" protect the hand-managed skills
    # (modules/ai/claude-code.nix's home.file entries) from the rsync
    # --delete this module runs on every activation.
    excludePatterns = [ "/.system" "/mnemon" "/nixapply" "/laya" "/skills" ];
  };
}
