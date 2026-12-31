{
  config,
  pkgs,
  lib,
  ...
}:

let
  lanzaboote = builtins.getFlake "github:nix-community/lanzaboote/v1.1.0";
  system = "x86_64-linux";

  clearSavedBootEntry = pkgs.writeShellScript "clear-saved-boot-entry" ''
    var=/sys/firmware/efi/efivars/LoaderEntryLastBooted-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f
    [ -e "$var" ] || exit 0
    ${pkgs.e2fsprogs}/bin/chattr -i "$var"
    rm -f "$var"
  '';
in
{
  imports = [
    <home-manager/nixos>
    ./hardware-configuration.nix
    ../../server.nix
    lanzaboote.nixosModules.lanzaboote

    # Granular Modules
    ../../modules/core/nix.nix
    ../../modules/core/system.nix
    ../../modules/core/user.nix
    ../../modules/core/packages.nix
    ../../modules/core/flakes.nix
    ../../modules/core/monitoring.nix
    ../../modules/desktop/hyprland.nix
    ../../modules/hardware/audio.nix
    ../../modules/hardware/printer.nix
    ../../modules/hardware/extprojects.nix
    ../../modules/services/tailscale.nix
    ../../modules/services/cloudflared.nix
    ../../modules/services/virtualisation.nix
    ../../modules/services/home-server.nix
    ../../modules/services/ollama.nix
    ../../modules/services/laya.nix
  ];

  # Bootloader
  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
    settings = {
      default = "@saved";
    };
  };

  system.activationScripts.clearSavedBootEntry.text = "${clearSavedBootEntry}";
  systemd.services.clear-saved-boot-entry = {
    description = "Forget systemd-boot's last-booted NixOS entry";
    wantedBy = [ "multi-user.target" ];
    after = [ "sys-firmware-efi-efivars.mount" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = clearSavedBootEntry;
    };
  };

  # Attempting to use newer kernel version
  # boot.kernelPackages = pkgs.linuxPackages_6_6;
  boot.kernelParams = [ "nowatchdog" ];
  systemd.settings.Manager = {
    RuntimeWatchdogSec = 0;
    ShutdownWatchdogSec = 0;
  };

  # Auto login
  services.greetd = {
    enable = true;
    settings = {
      initial_session = {
        command = "Hyprland";
        user = "elliancarlos";
      };
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd Hyprland";
        user = "greeter";
      };
    };
  };

  networking.hostName = "carmenere";
  networking.networkmanager = {
    enable = true;
    dns = "default";
  };
  networking.nameservers = [
    "1.1.1.1"
    "8.8.8.8"
  ];
  networking.nat = {
    enable = true;
    internalInterfaces = [ "virbr0" ];
  };

  # Desktop constraint: NO wireless or bluetooth
  networking.wireless.enable = lib.mkForce false;
  hardware.bluetooth.enable = lib.mkForce false;

  # Keymap and display manager
  services.xserver = {
    enable = false;
    xkb = {
      layout = "us";
      variant = "intl";
    };
    displayManager.lightdm.enable = false;
  };
  console.keyMap = "us-acentos";
  services.displayManager.sddm.enable = false;
  services.displayManager.gdm.enable = false;

  # Hardware specifics
  hardware = {
    # mwProCapture.enable = true;
    keyboard.qmk.enable = true;
    graphics = {
      enable = true;
      extraPackages = with pkgs; [ rocmPackages.clr.icd ];
    };
  };
  services.udev.packages = [ pkgs.via ];

  # Desktop extra packages
  environment.systemPackages = with pkgs; [
    sbctl
  ];

  # Flip to false once VM tooling lives in per-project flakes.
  custom.vms.enable = true;
  custom.docker.enable = true;

  # System Upgrade
  system.autoUpgrade.enable = true;
  system.autoUpgrade.allowReboot = true;

  # Gaming
  programs.steam = {
    enable = false;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
    localNetworkGameTransfers.openFirewall = true;
  };

  # --- Build parallelism (12 cores, 31 GiB RAM) ---
  nix.settings = {
    max-jobs = 4;
    cores = 6;
  };

  # --- Build memory cap ---
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "8G";
    MemoryMax = "10G";
  };

  # --- Swap ---
  swapDevices = [
    { device = "/dev/disk/by-uuid/83963e87-2ccd-4d81-b1ab-0cd50f2ce6f9"; }
  ];

  system.stateVersion = "25.05";
}
