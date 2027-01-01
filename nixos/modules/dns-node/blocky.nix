{
  config,
  lib,
  ...
}:
let
  hagezi = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard";
  recursion = "tcp+udp:127.0.0.1:5304";
in
{
  # The filter for the networks dnsdist sends here: everyone but servers, containers and management.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    services.blocky = {
      enable = true;
      settings = {
        # The HTTP port can also switch blocking off, so it stays on loopback.
        ports = {
          dns = "127.0.0.1:5303";
          http = "127.0.0.1:4000";
        };
        upstreams = {
          init.strategy = "fast";
          groups.default = [ recursion ];
        };
        bootstrapDns = [ { upstream = recursion; } ];
        # dnsdist names the client in the subnet option.
        ecs = {
          useAsClient = true;
          forward = false;
        };
        # What dnsdist and announce.nix ask to see whether Blocky answers.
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
          ignore.domains = [ "blocky-check.internal.greyrock.io" ];
        };
      };
    };

    systemd.services.blocky = {
      startLimitIntervalSec = 0;
      serviceConfig.RestartSec = "2s";
    };
  };
}
