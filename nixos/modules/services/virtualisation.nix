{ config, lib, pkgs, ... }:

{
  options.custom.vms.enable = lib.mkEnableOption "VM tooling (libvirt, virt-manager, qemu, libguestfs)";
  options.custom.docker.enable = lib.mkEnableOption "rootless Docker (with the compose plugin)";

  config = lib.mkMerge [
    (lib.mkIf config.custom.vms.enable {
      virtualisation.libvirtd.enable = true;
      programs.virt-manager.enable = true;

      users.users.elliancarlos.extraGroups = [ "libvirtd" "libvirt-qemu" ];

      environment.systemPackages = with pkgs; [
        libvirt
        libguestfs-with-appliance
        guestfs-tools
        (import <nixos-stable> {
          inherit system;
          config.allowUnfree = true;
        }).qemu_full
      ];
    })

    # Rootless on purpose: membership of the `docker` group is root-equivalent.
    # The rootless daemon runs as elliancarlos and exposes its socket through
    # DOCKER_HOST (setSocketVariable). Data lives on /mnt/nixdata because the
    # root disk is tight.
    (lib.mkIf config.custom.docker.enable {
      virtualisation.docker.rootless = {
        enable = true;
        setSocketVariable = true;
        daemon.settings.data-root = "/mnt/nixdata/docker";
      };

      systemd.tmpfiles.rules = [ "d /mnt/nixdata/docker 0710 elliancarlos users -" ];
    })
  ];
}
