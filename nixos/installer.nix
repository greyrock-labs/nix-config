# An installer with one host's whole system on it, for a host without which there is no internet: the router. It is a bootable image for a
# USB stick or the BMC (docs/servers/README.md, "The router"); nothing is installed before the owner types the host's name.
# From zariel's gateway-installer. `host` is the host's evaluated configuration.
{
  host,
  recipient ? null, # a file with the public age key, for the test
}:
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  cfg = host.config;
  name = cfg.networking.hostName;
  system = cfg.system.build.toplevel;
  disks = map (d: d.device) (lib.attrValues cfg.disko.devices.disk);
  passwordFile = cfg.mySystem.consolePasswordFile;
  # Who can open the host's sops files. The line in .sops.yaml has the host's name.
  known = lib.findFirst (m: m != null) null (
    map (builtins.match " *${name}: &${name} (age1pq1[a-z0-9]+)") (
      lib.splitString "\n" (builtins.readFile ../.sops.yaml)
    )
  );
  recipientFile =
    if recipient != null then recipient else pkgs.writeText "recipient" (lib.head known);
  install = pkgs.writeShellApplication {
    name = "install-${name}";
    runtimeInputs = [
      pkgs.age
      pkgs.mkpasswd
      pkgs.sbctl
      pkgs.util-linux
      config.system.build.nixos-install
    ];
    # The disks are words of the script, not of the one who calls it.
    text = ''
      [ "$(id -u)" = 0 ] || { echo "run it with sudo" >&2; exit 1; }
      umask 077
      work=$(mktemp -d /run/install-XXXXXX)
      trap 'rm -rf "$work"' EXIT

      echo "This installs ${name} and erases:"
      disks=(${lib.escapeShellArgs disks})
      for disk in "''${disks[@]}"; do
        [ -b "$disk" ] || { echo "$disk is not in this machine" >&2; exit 1; }
        lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,LABEL,MOUNTPOINTS "$disk"
      done
      read -r -p "Type the host's name to erase it: " answer
      [ "$answer" = ${lib.escapeShellArg name} ] || { echo "nothing was changed" >&2; exit 1; }
    ''
    + lib.optionalString cfg.mySystem.traits.sops ''

      # Asked first, because without it the host starts without a secret, and nothing is erased for that.
      echo "${name}'s age key (AGE-SECRET-KEY-PQ-...), from the owner's 1Password. It is not shown:"
      read -r -s key
      printf '%s\n' "$key" >"$work/key"
      unset key
      [ "$(age-keygen -y "$work/key")" = "$(cat ${recipientFile})" ] || {
        echo "that is not the key that ${name}'s secrets are encrypted for; nothing was changed" >&2
        exit 1
      }
    ''
    + lib.optionalString (passwordFile != null) ''

      echo "root's password for the console, from the owner's 1Password. It is not shown:"
      IFS= read -r -s password
      echo "Once more:"
      IFS= read -r -s again
      [ -n "$password" ] && [ "$password" = "$again" ] || { echo "not the same; nothing was changed" >&2; exit 1; }
      printf '%s' "$password" | mkpasswd -m yescrypt -s >"$work/password"
      unset password again
    ''
    + ''

      # Asks for the disk's passphrase when the disk is encrypted.
      ${cfg.system.build.destroyFormatMount}/bin/disko-destroy-format-mount --yes-wipe-all-disks
    ''
    + lib.optionalString cfg.mySystem.traits.sops ''
      install -D -m 400 "$work/key" /mnt${cfg.sops.age.keyFile}
    ''
    + lib.optionalString (passwordFile != null) ''
      install -D -m 400 "$work/password" /mnt${passwordFile}
    ''
    + lib.optionalString cfg.mySystem.boot.secureBoot.enable ''
      # New keys, which the owner enrolls after the first start (docs/migration/secure-boot.md). Until then Secure Boot is off.
      mkdir -p /mnt/var/lib/sbctl
      # Mounted for this command alone: what stays mounted would keep the disk busy for the next try.
      mkdir -p /var/lib/sbctl
      unshare --mount sh -ec 'mount --bind /mnt/var/lib/sbctl /var/lib/sbctl; sbctl create-keys'
    ''
    + ''
      nixos-install --system ${system} --no-root-passwd --no-channel-copy --option substituters ""
      sync
      echo "${name} is installed. Take the installer out and restart."
    '';
  };
in
{
  imports = [ (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix") ];

  assertions = [
    {
      assertion = cfg.mySystem.traits.sops && recipient == null -> known != null;
      message = ".sops.yaml has no age1pq1 key for ${name}.";
    }
  ];

  isoImage.storeContents = [ system ];
  # Larger than with xz and made much faster.
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";
  image.baseName = lib.mkForce "${name}-installer";

  networking.hostName = lib.mkForce "${name}-installer";
  # The script is for the console. A laptop on the router's port for repairs gets SSH too.
  networking.networkmanager.enable = lib.mkForce false;
  networking.wireless.enable = lib.mkForce false;
  networking.useDHCP = lib.mkForce false;
  systemd.network = {
    enable = true;
    wait-online.enable = false;
  }
  // lib.optionalAttrs cfg.mySystem.traits.gateway {
    networks."10-rescue" = {
      matchConfig.PermanentMACAddress = cfg.mySystem.gateway.ports.rescue;
      address = [ (import ./modules/gateway/networks.nix).rescue.address ];
      networkConfig.ConfigureWithoutCarrier = true;
    };
  };
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  users.users.root.openssh.authorizedKeys.keyFiles = [
    ./keys/todd.pub
    ./keys/tank.pub
  ];
  documentation.enable = lib.mkForce false;
  environment.systemPackages = [ install ];
  system.stateVersion = config.system.nixos.release;
}
