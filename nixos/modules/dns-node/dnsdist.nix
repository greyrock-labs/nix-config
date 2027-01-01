{
  config,
  lib,
  ...
}:
let
  addresses = import ../../addresses.nix;
  zones = import ../bind/internal-zones.nix;
  cfg = config.mySystem.dnsNode;
in
{
  # The front of a DNS node: who gets which query, and what happens when a part cannot answer.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    services.dnsdist = {
      enable = true;
      listenAddress = "127.0.0.1";
      extraConfig = ''
        setSecurityPollSuffix("")
        addLocal("${cfg.address}:53")
        addLocal("${addresses.dnsShared}:53")
        addLocal("127.0.0.1:5304")
        setACL({"127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"})
        setServerPolicy(firstAvailable)
        setServFailWhenNoServer(true)
        setECSSourcePrefixV4(32)
        -- A client's own subnet option must not choose its blocklists.
        setECSOverride(true)
        webserver("127.0.0.1:8083")
        setWebserverConfig({acl="127.0.0.1", statsRequireAuthentication=false})

        math.randomseed(os.time())
        -- A new name each time, so that neither a cache nor a stale answer can satisfy it. The VPSs answer everything below it.
        local function upstreamCheck()
          return newDNSName(string.format("c%d.upstream-check.internal.greyrock.io.", math.random(1, 2^30))), DNSQType.A, DNSClass.IN
        end

        -- BIND asks recursion itself for an alias to a public name, so it may take as long as Knot below.
        newServer({address="127.0.0.1:5301", name="bind", pool="bind", checkName="internal.greyrock.io.", checkType="SOA", mustResolve=true, udpTimeout=6})
        newServer({address="127.0.0.1:5303", name="blocky", pool="blocky", useClientSubnet=true, checkName="blocky-check.internal.greyrock.io.", mustResolve=true})
        -- Knot gives a VPS two seconds before it asks the other, which is as long as dnsdist would wait for it.
        newServer({address="127.0.0.1:5302", name="knot", pool="recursion", order=1, checkFunction=upstreamCheck, checkTimeout=1500, maxCheckFailures=3, mustResolve=true, udpTimeout=6})
        ${lib.concatMapStrings (f: ''
          newServer({address="${f.address}:853", name="${f.hostname}", pool={"recursion", "fallback"}, order=2, tls="openssl", subjectName="${f.hostname}", validateCertificates=true, checkInterval=5, checkTimeout=1500})
        '') cfg.fallback}
        -- When the internet is gone every check above fails. Knot still has old answers, on this port without trying first.
        newServer({address="127.0.0.1:5305", name="knot-stale", pool={"recursion", "knot"}, order=3, healthCheckMode="up", udpTimeout=6})

        local internal = newSuffixMatchNode()
        ${lib.concatMapStrings (z: ''
          internal:add(newDNSName("${z}."))
        '') ([ zones.internal ] ++ zones.privateReverse ++ zones.reverse)}
        local ours = newSuffixMatchNode()
        ours:add(newDNSName("greyrock.io."))

        addAction(AllRule(), LuaAction(function(dq) dq:setRestartable() return DNSAction.None end))
        addAction(DSTPortRule(5304), PoolAction("recursion"))
        -- Another node asks these before it reboots: whether this one's Blocky and Knot answer (default.nix).
        addAction(QNameRule("blocky-check.internal.greyrock.io."), PoolAction("blocky"))
        addAction(QNameRule("knot-check.internal.greyrock.io."), PoolAction("knot"))
        addAction(SuffixMatchNodeRule(internal), PoolAction("bind"))
        -- BIND has only SOA and NS for the name itself and would hide the public mail records.
        addAction(QNameRule("greyrock.io."), PoolAction("recursion"))
        addAction(SuffixMatchNodeRule(ours), PoolAction("bind"))
        addAction(NetmaskGroupRule({"10.1.20.0/24", "10.1.30.0/24", "10.1.99.0/24", "127.0.0.0/8", "172.16.0.0/12"}), PoolAction("recursion"))
        addAction(AllRule(), PoolAction("blocky"))

        -- The rules above do not run again for a restarted query, so the pool is chosen here.
        local function restartOn(pool)
          return LuaResponseAction(function(dr)
            dr.pool = pool
            dr:restart()
            -- Not None: the response is gone, and a rule that still looked at it would end a TCP connection.
            return DNSResponseAction.Allow
          end)
        end
        local function from(pool)
          return LuaRule(function(dr) return dr.pool == pool end)
        end
        -- Only when BIND knows nothing: an alias whose target is missing has an answer, and stays.
        addResponseAction(AndRule({RCodeRule(DNSRCode.NXDOMAIN), RecordsCountRule(DNSSection.Answer, 0, 0), SuffixMatchNodeRule(ours), NotRule(SuffixMatchNodeRule(internal)), from("bind")}), restartOn("recursion"))
        addResponseAction(AndRule({RCodeRule(DNSRCode.SERVFAIL), from("recursion")}), restartOn("fallback"))
      '';
    };
  };
}
