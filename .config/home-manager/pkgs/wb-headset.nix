# wb-headset (waybar-headsetcontrol) -- a ratatui TUI + waybar module
# wrapping the `headsetcontrol` CLI: shows headset battery in waybar and
# opens an interactive sidetone-control menu on click.
# https://github.com/Henriklmao/waybar-headsetcontrol -- not in nixpkgs.
{ pkgs, lib, ... }:
let
  pin = (import ../pins.nix).wb-headset;
  src = pkgs.fetchFromGitHub {
    inherit (pin) owner repo rev;
    hash = "sha256-LbEq4DHMy1TUOjHDTApbgt0wAH+aFI9DKdoRe+mKqMQ=";
  };
in
pkgs.rustPlatform.buildRustPackage {
  pname = "wb-headset";
  version = "0.2.0";
  inherit src;

  # Cargo.lock is committed upstream (as of the pinned rev -- see pins.nix),
  # so the vendored dependency set is reproduced straight from it; no
  # separate cargoHash to maintain.
  cargoLock.lockFile = "${src}/Cargo.lock";

  # Upstream's CLI tests run a fake headsetcontrol that calls `cat` from
  # /usr/bin:/bin, which don't exist in the Nix sandbox.
  doCheck = false;

  meta = {
    description = "Waybar module + TUI for headset battery/sidetone via HeadsetControl";
    homepage = "https://github.com/Henriklmao/waybar-headsetcontrol";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
    mainProgram = "headset-tui"; # upstream renamed the binary from wb-headset after the 4a92e6f pin
  };
}
