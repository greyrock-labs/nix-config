{ lib, ... }:
{
  # Names under greyrock.io that a module on this host wants in home DNS (dns-01's Technitium), declared beside the
  # service they belong to, so disabling the service removes its name. Every site of mySystem.internalCaddy is added by
  # internal-caddy.nix; a service that is not behind Caddy sets its own entry. The records of all hosts together are
  # kubernetes/dns/dnsendpoint.yaml (nixos/dns-endpoint.nix; docs/dns-records.md). A machine's own name
  # (<host>.internal.greyrock.io) is not one of these: it comes from NetBox.
  options.mySystem.dnsRecords = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          address = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "10.1.20.12";
            description = "The address the name points at: an A record, or AAAA for an IPv6 address.";
          };
          cname = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "nas.internal.greyrock.io";
            description = "The full name this one is an alias of (a CNAME), instead of `address`.";
          };
        };
      }
    );
    default = { };
    example = lib.literalExpression "{ satisfactory.address = addresses.nas; }";
    description = "Names in home DNS, by the part before greyrock.io (`registry` is registry.greyrock.io).";
  };
}
