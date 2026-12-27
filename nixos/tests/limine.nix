# Boots a machine through Limine as nixos/modules/limine.nix sets it up, with or without Secure Boot, and takes a picture of
# the menu. CI only evaluates it. Run by hand on a machine with /dev/kvm; the pictures are in the result:
#   nix build -L .#checks.x86_64-linux.limine-desktop   (Secure Boot, the desktops' nixpkgs)
#   nix build -L .#checks.x86_64-linux.limine-server    (the servers' nixpkgs)
{
  pkgs,
  lib,
  modules,
  specialArgs,
  secureBoot,
}:
pkgs.testers.runNixOSTest {
  name = "limine-${if secureBoot then "desktop" else "server"}";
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
        mySystem.traits.${if secureBoot then "desktop" else "server"} = true;
        mySystem.boot = {
          enable = true;
          loader = "limine";
          limine.windowsEsp = "62bed647-8ec0-4cf1-afa5-5283f4406fa7";
        };
        boot.loader.timeout = lib.mkForce 8;
        virtualisation = {
          useBootLoader = true;
          useEFIBoot = true;
          efi.keepVariables = true;
        };
      }
      (lib.optionalAttrs secureBoot {
        mySystem.boot.secureBoot.enable = true;
        # The machine's own keys, which a real one makes by hand (docs/migration/secure-boot.md).
        boot.loader.limine.secureBoot = {
          autoGenerateKeys = true;
          autoEnrollKeys = {
            enable = true;
            extraArgs = [ "--yes-this-might-brick-my-machine" ];
          };
        };
      })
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

    with subtest("installing again, as every deployment does, still boots"):
        machine.succeed("/run/current-system/bin/switch-to-configuration boot >&2")
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")
  ''
  + lib.optionalString secureBoot ''
    assert "enabled (user)" in machine.succeed("bootctl status 2>/dev/null")
  '';
}
