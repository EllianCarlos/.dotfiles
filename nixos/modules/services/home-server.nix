# Home server: torrents, audiobooks, ebooks and ebook uploads.
#
# Everything here is OFF by default (wantedBy = []), reachable only from the LAN
# interface, and toggled with a helper: torrent | audiobooks | kavita |
# ebook-upload  (on|off|status).
#
# Migrating to another machine: import this file, then adjust the `site` block
# (data disk, NIC, user, LAN IP). Libraries/accounts live in each app's state
# dir (/var/lib/{audiobookshelf,kavita,filebrowser,rtorrent}); copy those too.
{ config, pkgs, lib, ... }:

let
  site = {
    user = "elliancarlos"; # owns the libraries
    lanIface = "eno1"; # ports are opened on this interface only
    lanIp = "192.168.15.8"; # shown by the helpers (DHCP; update if it changes)
    data = "/mnt/nixdata"; # big second disk; must NOT be world-writable
  };

  torrentsDir = "${site.data}/torrents";
  audiobooksDir = "${site.data}/audiobooks";
  ebooksDir = "${site.data}/Projects/ebooks";

  ports = {
    floodUi = 8112; # localhost only
    rtorrentPeer = 50000;
    audiobookshelf = 13378;
    kavita = 5000;
    filebrowser = 8082;
  };

  # `name on|off|status` for one or more systemd units. `lan` adds the LAN URL.
  mkToggle = { name, units, port, lan ? true }:
    pkgs.writeShellScriptBin name ''
      case "$1" in
        on)  sudo systemctl start ${units} && echo "up: http://localhost:${toString port}${lib.optionalString lan " (LAN: http://${site.lanIp}:${toString port})"}" ;;
        off) sudo systemctl stop ${units} && echo "stopped" ;;
        status) systemctl is-active ${units} ;;
        *) echo "usage: ${name} on|off|status" >&2; exit 1 ;;
      esac
    '';

  kavitaToken = "/var/lib/kavita-token";
in
{
  # ---------------------------------------------------------------- torrents
  services.rtorrent = {
    enable = true;
    port = ports.rtorrentPeer;
    # Downloads live on the second ext4 disk (NTFS /mnt/outros can't carry the
    # rtorrent user's ownership). Session state stays in /var/lib/rtorrent.
    downloadDir = torrentsDir;
    openFirewall = true;

    # The module's defaults target private trackers (DHT/PEX/UDP off). These
    # are appended after them and rtorrent applies the last `.set` per key.
    # UDP trackers are re-enabled since most public magnets rely on them.
    configText = lib.mkAfter ''
      # DHT/PEX stay off (module default): magnets still resolve through the
      # trackers embedded in them. Flip dht.mode to auto if bare-hash magnets stall.
      dht.mode.set = disable
      protocol.pex.set = no
      trackers.use_udp.set = yes
      # Obfuscate the stream from ISP shaping (rtorrent 0.16 syntax; the old
      # require_RC4 flags are gone). Peers without encryption still connect.
      protocol.encryption.set = prefer
      # New downloads world-readable (default umask leaves them 0750).
      system.umask.set = 0022
    '';
  };

  # Web UI on localhost only: http://localhost:8112
  services.flood = {
    enable = true;
    port = ports.floodUi;
    openFirewall = false;
    extraArgs = [ "--rtsocket=${config.services.rtorrent.rpcSocket}" ];
  };

  # --------------------------------------------------------------- audiobooks
  # Library at ${audiobooksDir}; add it in the web UI on first run. Cozy was
  # dropped: it trusts ID3 artist/composer tags and mixes up authors/readers.
  services.audiobookshelf = {
    enable = true;
    host = "0.0.0.0"; # reachable at http://<lan-ip>:13378
    port = ports.audiobookshelf;
    openFirewall = false; # opened per-interface below, not on every NIC
  };

  # ------------------------------------------------------------------- ebooks
  # Epub highlights + notes since 0.8.8. Library at ${ebooksDir}; add it in the UI.
  services.kavita = {
    enable = true;
    settings.Port = ports.kavita; # binds all interfaces; firewall limits it
    # TokenKey defaults to the "@token_key@" placeholder, replaced at start-up
    # with the contents of this file (kept out of the world-readable store).
    credentials.token_key = kavitaToken;
  };

  # Web upload/manage for the ebooks library (Kavita has no upload feature).
  services.filebrowser = {
    enable = true;
    settings = {
      address = "0.0.0.0"; # firewall limits it to the LAN
      port = ports.filebrowser;
      root = ebooksDir;
    };
  };

  # ------------------------------------------------------------------- wiring
  systemd.tmpfiles.rules = [
    "d ${torrentsDir} 2775 rtorrent rtorrent -"
    # Uploads write as the service user: group-writable + setgid so new files
    # keep the service group and you can still edit them.
    "d ${audiobooksDir} 2775 ${site.user} audiobookshelf -"
    "d ${ebooksDir} 2775 ${site.user} filebrowser -"
  ];

  # Generate the Kavita JWT signing secret once, before kavita first starts.
  systemd.services.kavita-token = {
    wantedBy = [ ];
    before = [ "kavita.service" ];
    requiredBy = [ "kavita.service" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.coreutils ];
    script = ''
      if [ ! -s ${kavitaToken} ]; then
        umask 077
        head -c 64 /dev/urandom | base64 --wrap=0 > ${kavitaToken}
      fi
    '';
  };

  # Off by default: no service starts at boot. Use the helpers below.
  systemd.services.rtorrent = {
    wantedBy = lib.mkForce [ ];
    unitConfig.RequiresMountsFor = [ torrentsDir ];
    serviceConfig = {
      LimitNOFILE = 16384;
      # rtorrent announces "stopped" to every tracker on SIGINT, which took ~40s;
      # cap the wait so `torrent off` doesn't feel hung.
      TimeoutStopSec = 10;
    };
  };
  systemd.services.flood = {
    wantedBy = lib.mkForce [ ];
    serviceConfig.SupplementaryGroups = [ config.services.rtorrent.group ];
  };
  systemd.services.audiobookshelf = {
    wantedBy = lib.mkForce [ ];
    unitConfig.RequiresMountsFor = [ audiobooksDir ];
  };
  systemd.services.kavita = {
    wantedBy = lib.mkForce [ ];
    unitConfig.RequiresMountsFor = [ ebooksDir ];
  };
  systemd.services.filebrowser = {
    wantedBy = lib.mkForce [ ];
    unitConfig.RequiresMountsFor = [ ebooksDir ];
  };

  # LAN only; rtorrent's peer port is opened by its own openFirewall above.
  networking.firewall.interfaces.${site.lanIface}.allowedTCPPorts = [
    ports.audiobookshelf
    ports.kavita
    ports.filebrowser
  ];

  environment.systemPackages = [
    (mkToggle { name = "torrent"; units = "rtorrent flood"; port = ports.floodUi; lan = false; })
    (mkToggle { name = "audiobooks"; units = "audiobookshelf"; port = ports.audiobookshelf; })
    (mkToggle { name = "kavita"; units = "kavita"; port = ports.kavita; })
    (mkToggle { name = "ebook-upload"; units = "filebrowser"; port = ports.filebrowser; })
  ];
}
