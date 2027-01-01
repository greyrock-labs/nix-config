# The trait `sops` (nixos/modules/secrets.nix) in VMs without a network, with hybrid age keys and sops files made for this test:
# `alpha` starts with it, `mover` comes from the OpenBao agent, as every host of today will. CI runs it when something in it
# changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.sops
#
# Not covered: the agent itself (nas.nix), so the test writes the files that the agent would have left on `mover`.
{
  pkgs,
  lib,
  modules, # every host's
  specialArgs,
}:
let
  # Made by sops from a .sops.yaml of the repository's form, and looked at by the check that CI runs on the real ones.
  files =
    pkgs.runCommand "sops-test-files"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
          (pkgs.python3.withPackages (p: [ p.pyyaml ]))
        ];
      }
      ''
        mkdir -p $out/keys; cd $out
        for k in owner alpha mover beta; do
          age-keygen -pq -o keys/$k.txt 2>/dev/null
          declare $k="$(age-keygen -y keys/$k.txt)"
        done
        cat >.sops.yaml <<EOF
        keys:
          owner: &owner $owner
          alpha: &alpha $alpha
          mover: &mover $mover
          beta: &beta $beta
        creation_rules:
          - path_regex: ^secrets/alpha/shared\.yaml$
            key_groups: [{ age: [*owner, *alpha, *beta] }]
          - path_regex: ^secrets/alpha/
            key_groups: [{ age: [*owner, *alpha] }]
          - path_regex: ^secrets/mover/
            key_groups: [{ age: [*owner, *mover] }]
          - path_regex: ^secrets/beta/
            key_groups: [{ age: [*owner, *beta] }]
        EOF
        make() {
          mkdir -p secrets/$(dirname $1)
          printf '%s\n' "$2" | sops encrypt --filename-override secrets/$1 --output secrets/$1 /dev/stdin
        }
        make alpha/app.yaml '{"token": "first", "user name": "someone"}'
        make alpha/steady.yaml '{"token": "steady"}'
        make alpha/shared.yaml '{"secret": "both ends"}'
        make beta/app.yaml '{"token": "not for alpha"}'
        make mover/app.yaml '{"token": "from sops"}'
        make mover/tsig.yaml '{"secret": "key from sops"}'
        python3 ${../../scripts/check-sops.py} .

        # The same repository after a new value.
        mkdir changed; cp -r .sops.yaml secrets changed; cd changed
        rm secrets/alpha/app.yaml
        make alpha/app.yaml '{"token": "second", "user name": "someone"}'
      '';

  # Writes what it read, so that the test sees the value a unit started with.
  reader = name: path: {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.LoadCredential = "secret:${path}";
    script = ''
      cat "$CREDENTIALS_DIRECTORY/secret" >/run/${name}.read
      exec sleep infinity
    '';
  };

  common =
    { config, ... }:
    {
      imports = modules;
      documentation.enable = false;
      virtualisation.vlans = [ ];
      mySystem = {
        traits.server = true;
        sops.directory = lib.mkDefault "${files}/secrets";
      };
      # These files are made by a derivation, which the evaluation must not wait for.
      sops.validateSopsFiles = false;
      # On a host nixos-anywhere brings it.
      system.activationScripts = {
        testKey = ''
          install -D -m 0400 ${files}/keys/${config.networking.hostName}.txt /var/lib/sops-nix/key.txt
        '';
        setupSecrets = lib.mkIf config.mySystem.traits.sops { deps = [ "testKey" ]; };
      };
      users.users.app = {
        isSystemUser = true;
        group = "app";
      };
      users.groups.app = { };
      system.stateVersion = "26.11";
    };
in
pkgs.testers.runNixOSTest {
  name = "sops";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.alpha =
    { config, ... }:
    {
      imports = [ common ];
      mySystem = {
        traits.sops = true;
        secrets = {
          app-env = {
            values = {
              token = {
                path = "hosts/alpha/app";
                key = "token";
              };
              # A path of the cluster's is a file of this host's.
              user = {
                path = "cluster/app";
                key = "user name";
              };
            };
            content = v: ''
              TOKEN=${v.token}
              USER=${v.user}
            '';
            owner = "app";
            group = "app";
            mode = "0440";
            units = [
              "app.service"
              "backup.service"
            ];
          };
          steady = {
            values.token = {
              path = "hosts/alpha/steady";
              key = "token";
            };
            content = v: v.token;
            units = [ "steady.service" ];
          };
          shared = {
            values.secret = {
              path = "hosts/alpha/shared";
              key = "secret";
            };
            content = v: v.secret;
            onDisk = "/var/lib/test-keys/shared";
          };
        };
      };
      systemd.services.app = reader "app" config.mySystem.secrets.app-env.path;
      # Started by a timer on a host, so a deployment must not start it.
      systemd.services.backup = {
        serviceConfig.Type = "oneshot";
        script = "touch /run/backup.ran";
      };
      systemd.services.steady = reader "steady" config.mySystem.secrets.steady.path;

      specialisation = {
        changed.configuration.mySystem.sops.directory = "${files}/changed/secrets";
        foreign.configuration.mySystem.secrets.foreign = {
          values.token = {
            path = "hosts/beta/app";
            key = "token";
          };
          content = v: v.token;
        };
      };
    };

  nodes.mover =
    { config, ... }:
    {
      imports = [ common ];
      mySystem = {
        traits.openbaoAgent = lib.mkDefault true;
        secrets = {
          app-env = {
            values.token = {
              path = "hosts/mover/app";
              key = "token";
            };
            content = v: "TOKEN=${v.token}";
            units = [ "app.service" ];
          };
          tsig = {
            values.secret = {
              path = "hosts/mover/tsig";
              key = "secret";
            };
            content = v: v.secret;
            group = "app";
            mode = "0440";
            onDisk = "/var/lib/test-keys/tsig";
            units = [ "tsig.service" ];
          };
        };
      };
      # The agent starts after the network, which this VM does not have.
      systemd.network.wait-online.enable = false;
      systemd.services.app = reader "app" config.mySystem.secrets.app-env.path;
      systemd.services.tsig = reader "tsig" config.mySystem.secrets.tsig.path;

      specialisation.sops.configuration.mySystem.traits = {
        openbaoAgent = false;
        sops = true;
      };
    };

  testScript = ''
    def switch(node, name):
        return f"/run/current-system/specialisation/{name}/bin/switch-to-configuration test 2>&1"


    def started(node, unit):
        return node.succeed(f"systemctl show -P InvocationID {unit}").strip()


    start_all()

    with subtest("a host gets its secrets at boot without a network"):
        alpha.wait_for_unit("multi-user.target")
        alpha.succeed("! ip -4 route show default | grep .")
        alpha.wait_until_succeeds("grep -x TOKEN=first /run/app.read && grep -x USER=someone /run/app.read")
        alpha.wait_until_succeeds("grep -x steady /run/steady.read")
        t.assertEqual(alpha.succeed("stat -Lc '%U %G %a' /run/secrets/rendered/app-env").strip(), "app app 440")
        t.assertEqual(alpha.succeed("stat -Lc '%U %G %a' /run/secrets/rendered/steady").strip(), "root root 400")
        t.assertEqual(alpha.succeed("cat /var/lib/test-keys/shared"), "both ends")

    with subtest("a file for another host does not open"):
        system = alpha.succeed("readlink -f /run/current-system").strip()
        out = alpha.fail(switch(alpha, "foreign"))
        assert "beta/app.yaml" in out and "decrypt" in out, out
        alpha.fail("test -e /run/secrets/rendered/foreign")
        alpha.succeed("grep -x TOKEN=first /run/secrets/rendered/app-env")
        alpha.succeed(f"{system}/bin/switch-to-configuration test")

    with subtest("a unit restarts when its secret changes, and only that one"):
        app, steady = started(alpha, "app"), started(alpha, "steady")
        alpha.succeed(switch(alpha, "changed"))
        alpha.wait_until_succeeds("grep -x TOKEN=second /run/app.read")
        t.assertNotEqual(started(alpha, "app"), app)
        t.assertEqual(started(alpha, "steady"), steady)
        alpha.fail("test -e /run/backup.ran")

    with subtest("a running host goes from the OpenBao agent to sops"):
        mover.wait_for_unit("openbao-agent-host.service")
        mover.succeed(
            "printf TOKEN=agent >/run/secrets/app-env",
            "install -D -m 0440 -g app <(printf 'key from the agent') /var/lib/test-keys/tsig",
        )
        mover.wait_until_succeeds("grep -x TOKEN=agent /run/app.read")
        mover.wait_until_succeeds("grep -x 'key from the agent' /run/tsig.read")
        mover.succeed("test -d /run/secrets && ! test -L /run/secrets")
        mover.succeed(switch(mover, "sops").replace(" test ", " dry-activate "))
        mover.succeed("test ! -L /run/secrets && grep -x TOKEN=agent /run/secrets/app-env")
        mover.succeed(switch(mover, "sops"))
        mover.wait_until_succeeds("grep -x 'TOKEN=from sops' /run/app.read")
        mover.wait_until_succeeds("grep -x 'key from sops' /run/tsig.read")
        mover.succeed("test -L /run/secrets && ! test -e /run/secrets/app-env")
        t.assertEqual(mover.succeed("stat -Lc '%U %G %a' /var/lib/test-keys/tsig").strip(), "root app 440")
        mover.fail("systemctl is-active openbao-agent-host.service")
        t.assertEqual(mover.succeed("systemctl --failed --no-legend --plain").strip(), "")
  '';
}
