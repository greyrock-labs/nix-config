# The installer with one host's system on it (nixos/installer.nix), without any network: it refuses a wrong name and a wrong key
# before it changes anything, and the disk it writes starts. The host is a small one with the router's disk: encrypted, with a key for
# sops and root's console password.
#   nix build -L .#checks.x86_64-linux.installer
{
  pkgs,
  lib,
  specialArgs,
  modules,
}:
let
  # Keys and a secret made for this test.
  files =
    pkgs.runCommand "installer-test-files"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
        ];
      }
      ''
        mkdir -p $out/secrets/gateway; cd $out
        for k in gateway other; do age-keygen -pq -o full 2>/dev/null; grep AGE-SECRET full >$k.key; age-keygen -y full >$k.pub; rm full; done
        printf '{"token": "the-secret"}' >plain.json
        sops encrypt --age "$(cat gateway.pub)" --input-type json --output-type yaml plain.json >secrets/gateway/proof.yaml
        rm plain.json
      '';
  qemu =
    (import (pkgs.path + "/nixos/lib/qemu-common.nix") { inherit (pkgs) lib stdenv; }).qemuBinary
      pkgs.qemu_test;
  iso =
    (lib.nixosSystem {
      inherit (pkgs.stdenv.hostPlatform) system;
      modules = [
        (import ../installer.nix {
          inherit host;
          recipient = "${files}/gateway.pub";
        })
        (pkgs.path + "/nixos/modules/testing/test-instrumentation.nix")
        {
          environment.etc."test/gateway.key".source = "${files}/gateway.key";
          environment.etc."test/other.key".source = "${files}/other.key";
          environment.etc."test/answers.exp".source = answers;
          environment.systemPackages = [ pkgs.expect ];
        }
      ];
    }).config.system.build.isoImage;
  # Types what the owner types, each after its question.
  answers = pkgs.writeText "answers.exp" ''
    set timeout 500
    lassign $argv name keyfile
    set key [string trim [read [open $keyfile]]]
    spawn install-gateway
    expect "Type the host's name*: "
    send -- "$name\r"
    expect {
      "age key*shown:" { send -- "$key\r" }
      eof { exit [lindex [wait] 3] }
    }
    expect {
      "for the console*shown:" { send -- "console-password\r" }
      eof { exit [lindex [wait] 3] }
    }
    expect "Once more:"
    send -- "console-password\r"
    expect "password for*"
    send -- "disk-passphrase\r"
    expect "again*"
    send -- "disk-passphrase\r"
    expect eof
    exit [lindex [wait] 3]
  '';
  host = lib.nixosSystem {
    inherit (pkgs.stdenv.hostPlatform) system;
    inherit specialArgs;
    modules = modules ++ [
      (
        { modulesPath, ... }:
        {
          imports = [
            (modulesPath + "/testing/test-instrumentation.nix")
            (modulesPath + "/profiles/qemu-guest.nix")
          ];
          networking.hostName = "gateway";
          # Its files are made while this is built.
          sops.validateSopsFiles = false;
          mySystem = {
            traits = {
              server = true;
              sops = true;
            };
            boot.enable = true;
            # The installer makes the keys. Enrolling them, the owner's step, is not tested here.
            boot.secureBoot.enable = true;
            consolePasswordFile = "/var/lib/console-password";
            sops.directory = "${files}/secrets";
            secrets.proof = {
              values.token = {
                path = "hosts/gateway/proof";
                key = "token";
              };
              content = v: v.token;
            };
          };
          boot.loader.timeout = 0;
          boot.loader.efi.canTouchEfiVariables = lib.mkForce true;
          disko.devices.disk.system = {
            type = "disk";
            device = "/dev/disk/by-id/virtio-system";
            content = {
              type = "gpt";
              partitions = {
                ESP = {
                  size = "500M";
                  type = "EF00";
                  content = {
                    type = "filesystem";
                    format = "vfat";
                    mountpoint = "/boot";
                    mountOptions = [ "umask=0077" ];
                  };
                };
                root = {
                  size = "100%";
                  content = {
                    type = "luks";
                    name = "cryptroot";
                    content = {
                      type = "filesystem";
                      format = "ext4";
                      mountpoint = "/";
                    };
                  };
                };
              };
            };
          };
          system.stateVersion = "26.11";
        }
      )
    ];
  };
in
pkgs.testers.runNixOSTest {
  name = "installer";
  nodes = { };
  requiredFeatures.kvm = true;
  testScript = ''
    import os
    import shutil
    import subprocess

    disk, firmware = os.path.join(os.getcwd(), "disk.qcow2"), os.path.join(os.getcwd(), "vars.fd")
    subprocess.check_call(["${pkgs.qemu_test}/bin/qemu-img", "create", "-f", "qcow2", disk, "12G"])
    shutil.copy("${pkgs.OVMF.variables}", firmware)
    os.chmod(firmware, 0o644)

    def computer(name, more):
        machine = create_machine(
            "${qemu} -m 3072 -smp 2 -nic none"
            " -drive if=pflash,format=raw,unit=0,readonly=on,file=${pkgs.OVMF.firmware}"
            f" -drive if=pflash,format=raw,unit=1,file={firmware}"
            f" -drive if=none,id=system,file={disk},format=qcow2 -device virtio-blk-pci,drive=system,serial=system"
            f" {more}",
            name=name,
        )
        # The driver ends only its own machines, and waits for the others for good.
        driver.machines_qemu.append(machine)
        return machine

    installer = computer("installer", "-device qemu-xhci -drive id=stick,file=${iso}/iso/gateway-installer.iso,if=none,readonly=on,format=raw -device usb-storage,drive=stick,bootindex=1")
    installer.start()
    installer.wait_for_unit("multi-user.target")

    def install(name, key):
        return installer.execute(f"expect -f /etc/test/answers.exp {name} {key} 2>&1", timeout=600)

    with subtest("without a network, and nothing is erased for a wrong name or key"):
        installer.fail("ip route | grep .")
        # What is on the disk, as before a reinstall.
        uuid = "6d2f1f0e-7c0b-4c55-9b0b-3a1f6c0d9e11"
        installer.succeed(f"mkfs.ext4 -q -U {uuid} /dev/disk/by-id/virtio-system")
        for name, key, refusal in [
            ("nas", "gateway", "nothing was changed"),
            ("gateway", "other", "not the key that gateway's secrets are encrypted for"),
        ]:
            status, output = install(name, f"/etc/test/{key}.key")
            assert status != 0 and refusal in output, output
            assert installer.succeed("blkid -p -o value -s UUID /dev/disk/by-id/virtio-system").strip() == uuid

    with subtest("it installs"):
        status, output = install("gateway", "/etc/test/gateway.key")
        print(output)
        assert status == 0
        installer.succeed("sync")
        installer.shutdown()

    with subtest("the disk starts, with its key, its secret and the console password"):
        gateway = computer("gateway", "")
        gateway.start()
        gateway.wait_for_console_text("passphrase for")
        gateway.send_console("disk-passphrase\n")
        gateway.wait_for_unit("multi-user.target")
        assert gateway.succeed("readlink -f /run/current-system").strip() == "${host.config.system.build.toplevel}"
        assert gateway.succeed("stat -c '%a %U' /var/lib/sops-nix/key.txt /var/lib/console-password").split() == ["400", "root"] * 2
        gateway.succeed("grep -q the-secret /run/secrets/rendered/proof")
        gateway.succeed("sbctl verify /boot/EFI/systemd/systemd-bootx64.efi", "test -s /var/lib/sbctl/keys/db/db.key")
        gateway.succeed("getent shadow root | grep -qF ':$y$'")
        # su takes a password only from a terminal, which script gives it.
        for password, status in [("console-password", 0), ("another-password", 1)]:
            su = "script -qec 'runuser -u nobody -- /run/wrappers/bin/su root -c true' /dev/null"
            assert gateway.execute(f"(sleep 2; echo {password}; sleep 5) | {su} >&2")[0] == status, password
  '';
}
