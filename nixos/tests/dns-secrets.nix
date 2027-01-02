# The secrets of the router and the DNS nodes for the tests `dhcp` and `dns`: age keys made for the test, sops files in the
# repository's form, and the module by which a VM reads its own.
{
  pkgs,
  lib,
  secondaries, # the DNS nodes, by host name
  reservations, # { <variant> = <the plain text>; }, each in a directory of its own
}:
let
  # As `openssl rand -base64 32` makes them.
  keys = {
    kea-gateway = "a2VhLWdhdGV3YXktMDEyMzQ1Njc4OWFiY2RlZmdoaWo=";
  }
  // lib.listToAttrs (
    map (
      host:
      lib.nameValuePair "transfer-${host}"
        {
          ns-01 = "dHJhbnNmZXItbnMtMDEtMDEyMzQ1Njc4OWFiY2RlZmc=";
          ns-02 = "dHJhbnNmZXItbnMtMDItMDEyMzQ1Njc4OWFiY2RlZmc=";
        }
        .${host}
    ) secondaries
  );
  hosts = [ "gateway" ] ++ secondaries;
  files =
    pkgs.runCommand "dns-test-secrets"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.sops
          (pkgs.python3.withPackages (p: [ p.pyyaml ]))
        ];
      }
      ''
        mkdir -p $out/keys; cd $out
        {
          echo keys:
          for k in owner agent ${toString hosts}; do
            age-keygen -pq -o keys/$k.txt 2>/dev/null
            echo "  $k: &$k $(age-keygen -y keys/$k.txt)"
          done
          echo creation_rules:
          echo '  - path_regex: ^secrets/gateway/reservations$'
          echo '    key_groups: [{ age: [*owner, *gateway, *agent] }]'
          echo '  - path_regex: ^secrets/gateway/'
          echo '    key_groups: [{ age: [*owner, *gateway] }]'
          for k in ${toString secondaries}; do
            echo "  - path_regex: ^secrets/$k/"
            echo "    key_groups: [{ age: [*owner, *gateway, *$k] }]"
          done
        } >.sops.yaml
        seal() { mkdir -p $(dirname $1); sops encrypt --filename-override $1 --output $1 "''${@:2}" /dev/stdin; }
        echo '{"secret": "${keys.kea-gateway}"}' | seal secrets/gateway/kea-ddns-tsig.yaml
        ${lib.concatMapStrings (host: ''
          echo '{"secret": "${keys."transfer-${host}"}"}' | seal secrets/${host}/bind-transfer-tsig.yaml
        '') secondaries}
        ${lib.concatStrings (
          lib.mapAttrsToList (variant: plain: ''
            mkdir ${variant}; cp -r .sops.yaml secrets ${variant}; cd ${variant}
            echo '${builtins.toJSON plain}' | seal secrets/gateway/reservations --input-type binary --output-type binary
            python3 ${../../scripts/check-sops.py} .
            cd ..
          '') reservations
        )}
      '';
in
{
  inherit keys;
  # Where a variant's files are, for `mySystem.sops.directory`.
  directory = variant: "${files}/${variant}/secrets";
  host = name: variant: {
    mySystem = {
      traits.sops = true;
      sops.directory = lib.mkDefault "${files}/${variant}/secrets";
    };
    sops.validateSopsFiles = false;
    system.activationScripts = {
      testKey = "install -D -m 0400 ${files}/keys/${name}.txt /var/lib/sops-nix/key.txt";
      setupSecrets.deps = [ "testKey" ];
    };
  };
}
