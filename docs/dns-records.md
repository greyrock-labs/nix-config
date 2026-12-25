# DNS records of services

A service's name under `greyrock.io` is declared in the module that runs the service, not in home-ops. Disabling the service
removes its name.

- **Behind Caddy:** nothing extra. Every entry in `mySystem.internalCaddy.sites` gets a record that points at the host's
  `mySystem.internalCaddy.address`. `sites.<name>.dns = false` leaves it out.
- **Not behind Caddy:** the module sets the record itself:

  ```nix
  mySystem.dnsRecords.satisfactory.address = addresses.nas; # A, or AAAA for an IPv6 address
  mySystem.dnsRecords.files.cname = "nas.internal.greyrock.io"; # an alias
  ```

The key is the part before `greyrock.io`. A machine's own name, `<host>.internal.greyrock.io`, does not belong here: it comes
from NetBox through dns-sync. The public names at Cloudflare (`public-edge`, `fluxer`, the resolvers' `.vps` names) are still
DNSEndpoints in home-ops, `kubernetes/apps/network/external-dns/cloudflare/`.

## Adding, changing or removing a name

1. Change the module.
2. Run `scripts/dns-records.sh`, which writes `kubernetes/dns/dnsendpoint.yaml` from every host's records.
3. Commit both. `nix flake check` (CI) fails while the file does not match the configuration (check `dns-records`), when
   two hosts declare the same name, and when a record has both or neither of `address` and `cname`.

It does not see the names home-ops itself publishes (HTTPRoutes and its own DNSEndpoints), so check there that a new name is free.

## How a record reaches DNS

The file is a DNSEndpoint labelled `dns-scope: internal`. Flux in the home-ops cluster reads this repository's GitHub mirror
(GitRepository `nix-config`, refreshed by a GitHub webhook on every push, hourly otherwise) and applies `kubernetes/dns`, and
nothing else here. The cluster's Technitium external-dns then writes the names to dns-01's Technitium and deletes those that are gone
from the file. The cluster side is `kubernetes/apps/network/external-dns/technitium/` in home-ops.

- Everything in `kubernetes/dns` is applied to the cluster: put no other manifest there.
- Flux and comin deploy a merge separately, so a new name can resolve shortly before or after its service runs.
- With the cluster down, names already written keep resolving; only changes wait.

Checked 2026-12-24, before the switch from the hand-written DNSEndpoints `nas`, `dns-hosts` and `resolvers` in home-ops: the generated
file has the same 14 names and addresses.
