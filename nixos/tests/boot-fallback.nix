# A server with Secure Boot that nobody sits at (nixos/modules/boot-fallback.nix): systems that do not start, each in
# another way, and a machine that hangs. The servers' nixpkgs.
#   nix build -L .#checks.x86_64-linux.boot-fallback
{
  pkgs,
  specialArgs,
}:
let
  # Runs in the initrd of a system that must not start.
  initrd = script: {
    boot.initrd.systemd.services.broken = {
      wantedBy = [ "initrd.target" ];
      before = [ "initrd.target" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig.Type = "oneshot";
      inherit script;
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "boot-fallback";
  node = { inherit specialArgs; };

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        ../modules/options.nix
        ../modules/boot.nix
        ../modules/limine.nix
        ../modules/secure-boot.nix
        ../modules/boot-fallback.nix
        specialArgs.inputs.lanzaboote.nixosModules.lanzaboote
      ];
      mySystem.traits.server = true;
      mySystem.boot = {
        enable = true;
        secureBoot.enable = true;
        fallback = {
          enable = true;
          units = [
            "multi-user.target"
            "needed.service"
          ];
          deadline = 30;
        };
      };
      # The machine makes and enrolls its own keys, which the owner does by hand on a real one (docs/migration/secure-boot.md).
      boot.lanzaboote = {
        autoGenerateKeys.enable = true;
        autoEnrollKeys = {
          enable = true;
          includeMicrosoftKeys = false;
          allowBrickingMyMachine = true;
        };
      };
      boot.loader.timeout = lib.mkForce 0;
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "failed-starts" ''
          cd ${../modules/gateway}
          export SWITCH_ADDRESS= VPSS= DEADLINE=1 SETTLE=1
          exec ${pkgs.python3}/bin/python3 -Bc 'import undo; print(*undo.failed_starts())'
        '')
      ];
      systemd.services.needed = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.mkDefault "${pkgs.coreutils}/bin/true";
        };
      };
      virtualisation = {
        useBootLoader = true;
        useEFIBoot = true;
        efi.keepVariables = true;
        diskSize = 4096;
        qemu.options = [
          "-device i6300esb"
          "-action watchdog=reset"
        ];
      };
      system.switch.enable = true;
      specialisation = {
        newer.configuration.environment.etc.which.text = "newer";
        panics.configuration = initrd "echo c >/proc/sysrq-trigger";
        emergency.configuration = {
          imports = [ (initrd "systemctl start --no-block emergency.target; sleep 1000") ];
          # The test driver's own, which would restart it before the timer does.
          boot.initrd.systemd.services.panic-on-fail.enable = false;
        };
        waits.configuration = initrd "sleep infinity";
        lacks-a-unit.configuration.systemd.services.needed.serviceConfig.ExecStart =
          "${pkgs.coreutils}/bin/false";
      };
    };

  testScript = ''
    def system():
        return machine.succeed("readlink -f /run/booted-system").strip()

    def boot_id():
        return machine.succeed("cat /proc/sys/kernel/random/boot_id")

    def install(name):
        new = machine.succeed(f"readlink -f {base}/specialisation/{name}").strip()
        machine.succeed(f"nix-env --profile /nix/var/nix/profiles/system --set {new}", f"{new}/bin/switch-to-configuration boot >&2")
        return new

    def back(boot, want, timeout=300):
        """Wait until the machine runs `want`, which may take several starts."""
        def runs(_):
            try:
                status, out = machine.execute("cat /proc/sys/kernel/random/boot_id; readlink -f /run/booted-system", timeout=5)
                return status == 0 and out.split()[0] != boot.strip() and out.split()[1] == want
            except Exception:
                machine.connected = False
                return False
        retry(runs, timeout)
        machine.wait_for_unit("multi-user.target")

    def newest():
        """The last generation's image, whose name ends with the count."""
        return machine.succeed("ls /boot/EFI/Linux | grep -v specialisation | sort -V | tail -1").strip()

    def restart(want):
        boot = boot_id()
        machine.execute("systemctl reboot >&2 &", check_return=False)
        machine.connected = False
        back(boot, want)

    machine.start(allow_reboot=True)
    machine.wait_for_unit("multi-user.target")
    base = system()

    with subtest("Secure Boot goes on"):
        machine.wait_until_succeeds("ls /boot/loader/keys/auto/PK.auth", timeout=60)
        machine.succeed(f"{base}/bin/switch-to-configuration boot >&2")
        restart(base)
        assert "enabled (user)" in machine.succeed("bootctl status 2>/dev/null")

    # Each of these starts three times by itself and then gives way, with nobody touching the machine.
    for name, why in (
        ("panics", "a panic in the initrd"),
        ("emergency", "the initrd's emergency shell"),
        ("waits", "an initrd that waits, as for a passphrase"),
        ("lacks-a-unit", "a unit that the router needs does not run"),
    ):
        with subtest(f"three starts that fail: {why}"):
            new = install(name)
            restart(base)
            assert newest().endswith("+0-3.efi"), newest()
            # And the router's check finds it by that name.
            assert new in machine.succeed(
                "failed-starts"
            ).split()

    with subtest("a system that starts stays"):
        new = install("newer")
        restart(new)
        machine.wait_for_unit("systemd-bless-boot.service")
        assert "+" not in newest(), newest()
        restart(new)

    with subtest("a machine that hangs restarts"):
        assert "i6300ESB" in machine.succeed("wdctl")
        boot = boot_id()
        # systemd stops for good and no longer tells the watchdog that it lives.
        machine.execute("kill -SEGV 1", check_return=False)
        machine.connected = False
        back(boot, new)
  '';
}
