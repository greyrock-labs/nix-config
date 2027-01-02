# Boots a desktop, or with `desktop = false` a server, through Limine as nixos/modules/limine.nix and secure-boot.nix set it up, with Secure Boot on, and takes a
# picture of the menu. CI runs it when something in it changed (scripts/flake-vm-tests.sh). Run it alone, on a machine with
# /dev/kvm, for the pictures, which are in the result:
#   nix build -L .#checks.x86_64-linux.limine (or limine-server)
{
  pkgs,
  lib,
  modules,
  specialArgs,
  desktop ? true,
}:
pkgs.testers.runNixOSTest {
  name = if desktop then "limine" else "limine-server";
  node = { inherit specialArgs; };

  nodes.machine = {
    imports = [
      ../modules/options.nix
      ../modules/boot.nix
      ../modules/limine.nix
    ]
    ++ modules;

    config = lib.mkMerge [
      {
        mySystem.traits = {
          inherit desktop;
          server = !desktop;
        };
        mySystem.boot = {
          enable = true;
          limine.enable = true;
          limine.windowsEsp = "62bed647-8ec0-4cf1-afa5-5283f4406fa7";
        };
        boot.loader.timeout = lib.mkForce 8;
        services.fwupd.enable = true;
        virtualisation = {
          useBootLoader = true;
          useEFIBoot = true;
          efi.keepVariables = true;
        };
      }
      {
        mySystem.boot.secureBoot.enable = true;
        # The machine's own keys, which a real one makes by hand (docs/migration/secure-boot.md).
        boot.loader.limine.secureBoot = {
          autoGenerateKeys = true;
          autoEnrollKeys = {
            enable = true;
            extraArgs = [ "--yes-this-might-brick-my-machine" ];
          };
        };
      }
    ];
  };

  testScript = ''
    import time

    machine.start()
    # Not machine.sleep, which sleeps in the guest and so waits until it is up.
    for second in range(2, 9, 2):
        time.sleep(2)
        machine.screenshot(f"menu-{second}s")
    machine.wait_for_unit("multi-user.target")

    conf = machine.succeed("cat /boot/limine/limine.conf")
    assert "term_background: 1e1e2e" in conf
    assert "/Windows" in conf
    assert "Limine" in machine.succeed("cat /sys/firmware/efi/efivars/LoaderInfo-* | tr -d '\\0'")

    with subtest("fwupd's program is signed"):
        machine.succeed("systemctl restart fwupd-efi.service")
        machine.succeed("ls /run/fwupd-efi/fwupd*.efi.signed")

    with subtest("installing again, as every deployment does, still boots"):
        machine.succeed("/run/current-system/bin/switch-to-configuration boot >&2")
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")

    assert "enabled (user)" in machine.succeed("bootctl status 2>/dev/null")

    with subtest("a deployment that cannot sign fails and leaves the machine bootable"):
        files = "sha256sum /boot/efi/limine/BOOTX64.EFI /boot/limine/limine.conf"
        before = machine.succeed(files)
        machine.succeed("mv /var/lib/sbctl/keys/db/db.key /root/db.key")
        machine.fail("/run/current-system/bin/switch-to-configuration boot >&2")
        assert machine.succeed(files) == before
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")
        assert "enabled (user)" in machine.succeed("bootctl status 2>/dev/null")
        machine.succeed("mv /root/db.key /var/lib/sbctl/keys/db/db.key")
        # As nixos-rebuild runs it: in a unit, without the PATH of a shell.
        machine.succeed("systemd-run --wait --collect --pipe --service-type=exec /run/current-system/bin/switch-to-configuration boot >&2")
  '';
}
