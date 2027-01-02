{ config, lib, ... }:
let
  # The VPSs' tunnel addresses (nixos/modules/resolver.nix).
  upstreams = [
    {
      address = [
        "10.254.53.2"
        "10.254.53.6"
      ];
    }
  ];
in
{
  # Everything that is not the house's own: cached, validated and asked of the two VPSs.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    mySystem.knot = {
      enable = true;
      settings = {
        network = {
          do-ipv6 = false;
          listen = [
            {
              interface = "127.0.0.1";
              port = 5302;
            }
            # dnsdist asks here when nothing outside answers.
            {
              interface = "127.0.0.1";
              port = 5305;
            }
          ];
        };
        cache.size-max = "500M";
        # An answer up to a day old when no upstream answers. Knot first tries the upstreams, for two to four seconds each
        # time, which is longer than many clients wait. So on port 5305 it gives the old answer at once. That
        # needs Lua, which Knot does not promise to keep stable; the test `dns` (internet-down) tells when it breaks.
        options.serve-stale = true;
        lua.script = ''
          package.loaded['kres_modules.stale_at_once'] = {
            layer = {
              produce = function (state, req)
                local qry = req:current()
                local address = req.qsource.dst_addr
                if not qry.flags.NO_CACHE and address ~= nil and ffi.C.kr_inaddr_port(address) == 5305 then
                  qry.stale_cb = serve_stale.callback
                end
                return state
              end,
            },
          }
          modules.load('stale_at_once < cache')
        '';
        # What the node asks to see whether Knot answers, without depending on anything outside (announce.nix).
        local-data.rules = [
          {
            name = "knot-check.internal.greyrock.io";
            address = "192.0.2.54";
            ttl = "5s";
          }
          # What comes when Blocky lets through what it has to block (shared-address.sh).
          {
            name = config.mySystem.dnsNode.blockedName;
            address = "192.0.2.57";
            ttl = "5s";
          }
        ];
        forward = [
          # The name by which dnsdist sees whether the VPSs answer. It is not signed.
          {
            subtree = "upstream-check.internal.greyrock.io";
            servers = upstreams;
            options.dnssec = false;
          }
          {
            subtree = ".";
            servers = upstreams;
          }
        ];
      };
    };
  };
}
