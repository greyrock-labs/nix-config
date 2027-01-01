{
  config,
  lib,
  pkgs,
  ...
}:
let
  # `upstreams.timeout` is the whole time for an answer, but over plain DNS the library below gives up after two seconds.
  # Look at the patch again with each new version: does Blocky still need it (createUpstreamClient)?
  blocky =
    assert lib.assertMsg (pkgs.blocky.version == "0.38.0")
      "Blocky is ${pkgs.blocky.version}: check blocky-timeout.patch (nixos/modules/dns-node/blocky.nix).";
    pkgs.blocky.overrideAttrs (old: {
      patches = old.patches or [ ] ++ [ ./blocky-timeout.patch ];
    });
  hagezi = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard";
  recursion = "tcp+udp:127.0.0.1:5304";
in
{
  # The filter for the networks dnsdist sends here: everyone but servers, containers and management.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    services.blocky = {
      enable = true;
      package = blocky;
      settings = {
        # The HTTP port can also switch blocking off, so it stays on loopback.
        ports = {
          dns = "127.0.0.1:5303";
          http = "127.0.0.1:4000";
        };
        upstreams = {
          init.strategy = "fast";
          # Knot needs up to four seconds when a VPS is away.
          timeout = "6s";
          groups.default = [ recursion ];
        };
        bootstrapDns = [ { upstream = recursion; } ];
        # Knot has the cache.
        caching.maxTime = "-1s";
        # dnsdist names the client in the subnet option.
        ecs = {
          useAsClient = true;
          forward = false;
        };
        # What dnsdist and another node's reboot check (default.nix) ask to see whether Blocky answers.
        customDNS.mapping."blocky-check.internal.greyrock.io" = "192.0.2.55";
        blocking = {
          blockType = "nxDomain";
          blockTTL = "2m";
          loading = {
            # Starts with the lists on the disk and fetches them afterwards.
            strategy = "fast";
            refreshPeriod = "4h";
            downloads = {
              timeout = "1m";
              attempts = 5;
              cooldown = "10s";
              cachePath = "/var/lib/blocky/lists";
            };
          };
          denylists = {
            # HaGeZi's files have `*.` in front of each name, which covers everything below it as well. The last three lists
            # are not made that way: they block only the names themselves.
            filtered =
              map (l: "${hagezi}/${l}.txt") (
                [
                  "pro.plus"
                  "tif"
                  "doh-vpn-proxy-bypass"
                ]
                ++ map (vendor: "native.${vendor}") [
                  "amazon"
                  "apple"
                  "huawei"
                  "lgwebos"
                  "oppo-realme"
                  "roku"
                  "samsung"
                  "tiktok"
                  "vivo"
                  "winoffice"
                  "xiaomi"
                ]
              )
              ++ [
                "https://cdn.jsdelivr.net/gh/hagezi/nrd@latest/domains/dga7.txt"
                "https://cdn.jsdelivr.net/gh/ShadowWhisperer/BlockLists@master/Lists/Typo"
                "https://cdn.jsdelivr.net/gh/StevenBlack/hosts@master/alternates/fakenews-only/hosts"
              ];
            guest = [ "${hagezi}/nsfw.txt" ];
          };
          allowlists.filtered = [
            ''
              *.mask-api.icloud.com
              *.tailscale.com
              *.greyrock.io
            ''
          ];
          clientGroupsBlock = {
            default = [ "filtered" ];
            "192.168.23.0/24" = [ "guest" ];
          };
        };
        rebindingProtection = {
          enable = true;
          allowedDomains = [
            "home.arpa"
            "greyrock.io"
            "plex.direct"
            "ipv4only.arpa"
          ];
        };
        prometheus.enable = true;
        log.format = "json";
        # To the journal; query-log.nix takes it from there.
        queryLog = {
          type = "console";
          ignore.domains = [
            "blocky-check.internal.greyrock.io"
            config.mySystem.dnsNode.blockedName
          ];
        };
      };
    };

    systemd.services.blocky = {
      startLimitIntervalSec = 0;
      serviceConfig.RestartSec = "2s";
    };
  };
}
