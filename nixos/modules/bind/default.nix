{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  zones = import ./internal-zones.nix;
  # For the name server's own address in a new zone.
  staticNames = import ../../dns-static.nix { inherit addresses; };
  allZones = [ zones.internal ] ++ zones.reverse;
  cfg = config.mySystem.bind;
  inherit (cfg) internal;
  host = config.networking.hostName;
  primary = internal.role == "primary";
  port = 5301;
  dir = config.services.bind.directory;
  keyDir = "/var/lib/dns-keys";

  zoneFile = zone: "${dir}/${zone}.zone";
  transferKey = h: "transfer-${h}";
  hostList =
    default: description:
    lib.mkOption {
      type = lib.types.listOf (lib.types.enum (lib.attrNames addresses));
      inherit default description;
    };

  inherit (cfg) keys;
  internalKeys =
    lib.listToAttrs (
      map (h: lib.nameValuePair (transferKey h) "hosts/${h}/bind-transfer-tsig") (
        internal.secondaries ++ lib.optional (!primary) host
      )
    )
    // lib.listToAttrs (
      map (h: lib.nameValuePair "kea-${h}" "hosts/${h}/kea-ddns-tsig") internal.updaters
    );
  keyFile = name: "${keyDir}/${name}.conf";

  # BIND has empty zones for private addresses built in, but not with a global `forward only`.
  empty = pkgs.writeText "empty.zone" ''
    $TTL 300
    @ IN SOA localhost. hostmaster.greyrock.io. 1 900 60 2419200 60
    @ IN NS localhost.
  '';

  # An empty zone, for the very first install and for the check of the configuration.
  seed =
    zone:
    pkgs.writeText "${zone}.zone" ''
      $TTL 300
      @ IN SOA ${host}.internal.greyrock.io. hostmaster.greyrock.io. 1 900 60 2419200 60
      @ IN NS ${host}.internal.greyrock.io.
      ${lib.optionalString (zone == zones.internal) "${host} IN A ${staticNames.${host} or cfg.address}"}
    '';

  prepareZones = pkgs.writeShellApplication {
    name = "bind-zones";
    runtimeInputs = [
      config.services.bind.package
      pkgs.dig
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = builtins.readFile ./bind-zones.sh;
  };

  notify = lib.optionalString (internal.secondaries != [ ]) ''
    also-notify { ${
      lib.concatMapStrings (
        h: ''${addresses.${h}.address} port ${toString port} key "${transferKey h}"; ''
      ) internal.secondaries
    }};
  '';

  zone =
    name:
    if primary then
      {
        master = true;
        file = zoneFile name;
        slaves = map (h: ''key "${transferKey h}"'') internal.secondaries;
        extraConfig = ''
          masterfile-format text;
          max-journal-size 10M;
          ${notify}
          update-policy {
            grant local-ddns zonesub ANY;
            ${lib.concatMapStrings (h: ''
              grant kea-${h} zonesub ${if name == zones.internal then "A" else "PTR"} DHCID;
            '') internal.updaters}
          };
        '';
      }
    else
      {
        master = false;
        file = zoneFile name;
        masters = map (
          h: ''${addresses.${h}.address} port ${toString port} key "${transferKey host}"''
        ) internal.primaries;
        # Its own key too, so that a primary that has lost its zones can fetch them back from here.
        extraConfig = ''
          allow-transfer { ${
            lib.concatMapStrings (h: ''key "${transferKey h}"; '') ([ host ] ++ internal.secondaries)
          }};
          allow-notify { key "${transferKey host}"; };
          min-retry-time 60;
          ${notify}
        '';
      };
in
{
  imports = [ ./static-records.nix ];

  # BIND with the house's own names (docs/servers/dns-redesign.md, "BIND"). No client asks it: the DNS nodes copy the zones.
  options.mySystem.bind = {
    enable = lib.mkEnableOption "BIND with the internal zones, on port 5301";
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.34";
      description = "The host's own address, where the other servers reach BIND; it listens on loopback as well.";
    };
    recursion = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether BIND also resolves other names, for this host only, through dnsdist's port for recursion (5304,
        ../dns-node/dnsdist.nix). An alias to a public name then gets a full answer, also from the fallback. BIND answers for
        every private address itself.
      '';
    };
    keys = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      internal = true;
      description = "Every TSIG key this server checks or presents: its name, and the OpenBao path that holds it.";
    };
    internal = {
      role = lib.mkOption {
        type = lib.types.enum [
          "primary"
          "secondary"
        ];
        description = "Whether the zones are changed here (the router) or copied from there.";
      };
      newZones = lib.mkOption {
        type = lib.types.listOf (lib.types.enum allZones);
        default = [ ];
        description = ''
          Primary only: the zones that may start empty when their file is missing. All of them for the very first install, a
          zone that is added for that one deployment, otherwise none: a primary fetches a lost zone from its secondaries,
          and does not start when it cannot, because they would copy the empty one.
        '';
      };
      primaries = hostList [ "gateway" ] "Secondary only: the hosts it copies the zones from.";
      secondaries = hostList [ ] "The hosts that copy the zones from here.";
      updaters = hostList [ ] "Primary only: the host itself, when its Kea registers names.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = primary || (internal.newZones == [ ] && internal.updaters == [ ]);
        message = "mySystem.bind.internal: newZones and updaters are for the primary.";
      }
      {
        assertion = lib.all (h: h == host) internal.updaters;
        message = "mySystem.bind.internal.updaters: only the host itself, because the firewall lets no other Kea reach BIND.";
      }
    ];

    mySystem.bind.keys = internalKeys;

    services.bind = {
      enable = true;
      directory = "/var/lib/named";
      ipv4Only = true;
      listenOn = [
        "127.0.0.1"
        cfg.address
      ];
      listenOnPort = port;
      listenOnIpv6 = [ "none" ];
      forwarders = lib.optional cfg.recursion "127.0.0.1 port 5304";
      forward = lib.mkIf cfg.recursion "only";
      extraOptions = ''
        recursion ${lib.boolToYesNo cfg.recursion};
        ${lib.optionalString cfg.recursion "allow-recursion { 127.0.0.1; };"}
        allow-query { any; };
        dnssec-validation no;
        allow-transfer { none; };
        minimal-responses yes;
        notify explicit;
      '';
      extraConfig = ''
        ${lib.concatMapStrings (name: ''
          include "${keyFile name}";
        '') (lib.attrNames keys)}
        statistics-channels { inet 127.0.0.1 port 8053 allow { 127.0.0.1; }; };
      '';
      zones =
        lib.genAttrs allZones zone
        // lib.optionalAttrs cfg.recursion (
          lib.genAttrs zones.privateReverse (_: {
            master = true;
            file = empty;
          })
        );
      # The build checks the configuration without the keys and the zones, which are on the machine only.
      preCheckConfig =
        lib.concatMapStrings (name: ''
          substituteInPlace $target --replace-fail 'include "${keyFile name}";' \
            'key "${name}" { algorithm hmac-sha256; secret "dGVzdA=="; };'
        '') (lib.attrNames keys)
        + lib.optionalString primary (
          lib.concatMapStrings (z: ''
            substituteInPlace $target --replace-fail 'file "${zoneFile z}";' 'file "${seed z}";'
          '') allZones
        );
    };
    networking.resolvconf.useLocalResolver = false;

    systemd.services.bind = {
      # In BIND's own unit: were this a unit that BIND requires, systemd would drop BIND's start when it fails and not
      # take it up again.
      preStart = lib.mkIf primary (
        lib.mkBefore ''
          ${lib.getExe prepareZones} ${
            lib.escapeShellArgs (
              [
                dir
                keyDir
                (toString port)
              ]
              ++ lib.concatMap (z: [
                z
                (if lib.elem z internal.newZones then "${seed z}" else "-")
              ]) allZones
              ++ [ "--" ]
              ++ map (h: "${addresses.${h}.address}=${transferKey h}") internal.secondaries
            )
          }
        ''
      );
      startLimitIntervalSec = 0;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = 30;
      };
    };

    # On the disk, so that BIND starts after a power cut without OpenBao.
    systemd.tmpfiles.rules = [ "d ${keyDir} 0711 root root -" ];
    mySystem.secrets = lib.mapAttrs' (
      name: path:
      lib.nameValuePair "tsig-${name}" {
        onDisk = keyFile name;
        group = "named";
        mode = "0440";
        units = [ "bind.service" ];
        values.secret = {
          inherit path;
          key = "secret";
        };
        content = v: ''
          key "${name}" { algorithm hmac-sha256; secret "${v.secret}"; };
        '';
      }
    ) keys;

    # The servers that copy the zones, and the primary, which asks a secondary for lost zones.
    # Not from `updaters`: the router's Kea asks on loopback.
    mySystem.firewall =
      let
        others = {
          protocols = [
            "tcp"
            "udp"
          ];
          inherit port;
          addresses = map (h: addresses.${h}.address) (
            lib.remove host (internal.secondaries ++ lib.optionals (!primary) internal.primaries)
          );
        };
      in
      lib.mkIf (others.addresses != [ ]) {
        allow = [ others ];
        # Notifications, copies, and lost zones that come back.
        connect = [ others ];
      };

    services.prometheus.exporters.bind = {
      enable = true;
      bindURI = "http://127.0.0.1:8053/";
      listenAddress = lib.mkDefault "127.0.0.1";
    };
  };
}
