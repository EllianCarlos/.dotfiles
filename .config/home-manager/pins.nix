# Single source of truth for every pinned upstream commit this config
# fetches directly (fetchTarball / builtins.getFlake), replacing formerly
# unpinned main/master-tracking fetches in mcp.nix, home.nix, and
# skills.nix. Consumed two ways:
#   - mcp.nix / home.nix / skills.nix `import` this to build the pinned
#     fetch URL / flake-ref -- so there is exactly one place that says
#     "this is the commit we're on" per dependency.
#   - pin-check.nix's check-nix-pins script reads this via
#     `nix eval --json --file`, so it never has to parse Nix source with
#     grep/regex -- it evaluates the real data through the real evaluator.
#
# To bump a pin: update `rev` here to the new upstream commit SHA. Nothing
# else needs to change.
{
  mcp-servers-nix = {
    owner = "natsukium";
    repo = "mcp-servers-nix";
    rev = "375174948a4e839e6b6cf9e8ac3c0afb99bbd921"; # upstream HEAD -- repo
    # cuts no tags.
  };
  claude-code-nix = {
    owner = "sadjow";
    repo = "claude-code-nix";
    rev = "5b23ed7550e2d6bcb9eeac9d982f8a31a76b715c"; # upstream HEAD (= latest tag)
  };
  agent-skills-nix = {
    owner = "Kyure-A";
    repo = "agent-skills-nix";
    rev = "6286dc27cb0dc3eb8eb3eea50d750efd54bdfc07"; # upstream HEAD -- repo
    # cuts no tags.
  };
  hermes-agent = {
    owner = "NousResearch";
    repo = "hermes-agent";
    rev = "a892beb8c6cd46b828145f73bc1285ed9da787e2"; # upstream HEAD as of 2026-12-29, past
    # release v0.23.6 (tag scheme moved from vYYYY.M.D to v0.x)
  };
  opencode-nixpkgs-pin = {
    owner = "NixOS";
    repo = "nixpkgs";
    rev = "31b8000bf598754cc6933a4637efa34e720e7bd6"; # opencode (nixpkgs HEAD as of 2026-12-29)
  };
  # zotero 10.0.4 (nixpkgs bae6f80, 2026-10-01) fails to build: its omni.ja
  # patch can't find AboutTranslations in ActorManagerParent.sys.mjs. Last
  # nixpkgs commit with a working zotero is 10.0.2. Unfreeze (drop `frozen`
  # and the zoteroPinned override in modules/packages.nix) once fixed upstream.
  zotero-nixpkgs-pin = {
    owner = "NixOS";
    repo = "nixpkgs";
    rev = "363fdbe57ed052c76e816e6270206b0cb348e53a"; # zotero 10.0.2
    frozen = true;
  };
  # fcitx5-mozc 2.30.5544.102 on current nixpkgs fails to build: Qt's uic
  # rejects "::mozc::gui::DictionaryContentTableWidget" in dictionary_tool.ui.
  # nixpkgs 363fdbe still has a cached, working build. Unfreeze (drop `frozen`
  # and the mozcPinned override in modules/desktop/input-method.nix) once fixed.
  mozc-nixpkgs-pin = {
    owner = "NixOS";
    repo = "nixpkgs";
    rev = "363fdbe57ed052c76e816e6270206b0cb348e53a"; # fcitx5-mozc 2.30.5544.102
    frozen = true;
  };
  loop-engineering = {
    owner = "cobusgreyling";
    repo = "loop-engineering";
    rev = "69679435d2be7944225de9ec1061d30952b8a3c5"; # upstream HEAD -- this
    # repo's tags (loop-worktree-vX, readiness-core-vX, vX) are per-subtool,
    # not one release line for the whole repo, so there's no single "latest
    # tag" to prefer over HEAD here; see project-pin-bump-prefer-tagged-release.
  };
  mattpocock-skills = {
    owner = "mattpocock";
    repo = "skills";
    rev = "558baad362af1352fb24c7998d758ba15ed8d581"; # upstream HEAD, past latest tag v1.3.2
  };
  mattpocock-skills-personal = {
    owner = "mattpocock";
    repo = "skills";
    rev = "ed37663cc5fbef691ddfecd080dff42f7e7e350d";
    frozen = true;
  };
  cursor-pstack = {
    owner = "cursor";
    repo = "plugins";
    rev = "af458a9b16b38f5777f6961c27cd628910380dfa"; # upstream HEAD (no tags checked)
  };
  resurrect-wezterm = {
    owner = "MLFlexer";
    repo = "resurrect.wezterm";
    rev = "65cbbbf6d2c76f3e36af7610a356fc190fcb6147";
  };
  wb-headset = {
    owner = "Henriklmao";
    repo = "waybar-headsetcontrol";
    rev = "f04262324c52cc0fde00df8a934a8bb2b34cfc24"; # upstream HEAD
    # (latest tag is v1.2.0). Changing
    # this also requires updating `hash` in pkgs/wb-headset.nix. See
    # project-pin-bump-prefer-tagged-release for why tag is normally preferred.
  };
  watermarks-remover = {
    owner = "guillaumemeyer";
    repo = "watermarks-remover";
    rev = "3f8e3e6148dd24a543c9b855c75df88cb3c82b9b"; # upstream HEAD, past
    # latest tag v0.7.0 (321d93d); no newer release.
    # See project-pin-bump-prefer-tagged-release.
  };
  academic-research-skills = {
    owner = "Imbad0202";
    repo = "academic-research-skills";
    rev = "d6dd43153fb7540e4b141083332ab8de115af928"; # upstream HEAD, past latest
    # tag v3.24.7 (8fe2f06). See project-pin-bump-prefer-tagged-release.
  };
  zen-browser = {
    owner = "0xc000022070";
    repo = "zen-browser-flake";
    rev = "9239ea01dc0f5a652df6a1e3119df34112a11c63"; # HEAD -- upstream's
    # tags are named "twilight-<hash>" per Zen Browser build, not per
    # flake release, so they track a different thing than this pin does.
    # HEAD is the flake's own moving pin to the latest Zen build.
  };
}
