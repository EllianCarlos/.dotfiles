{ ... }:

{
  systemd.tmpfiles.rules = [
    # Owned by the user (so they can write at the top level) but NOT
    # world-writable: nix refuses a build-dir under a world-writable path.
    "d /mnt/nixdata 0755 elliancarlos users -"
    "d /mnt/nixdata/Projects 0755 elliancarlos users -"
    "L /home/elliancarlos/ExtProjects - - - - /mnt/nixdata/Projects"
  ];
}
