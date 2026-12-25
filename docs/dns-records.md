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

Change the module and open a pull request; nothing else. A step of its `Flake check` job
(`scripts/ci-dns-records.sh`) renders every host's records, and when they differ from `kubernetes/dns/dnsendpoint.yaml` commits the new
file to the pull request's branch as `keymaker`. The checks then run again on that commit, the records are part of the diff, and
the merge brings them in. Pull the branch before pushing to it again; after a force-push CI adds the commit again.

The job fails when two hosts declare the same name, when a record has both or neither of `address` and `cname`, and when the
file still does not match (check `dns-records`). `scripts/dns-records.sh` writes the file locally.

The commit is pushed with a token of its own, because Forgejo starts no checks for what the automatic token pushes
([package hashes](dependencies.md#package-hashes) have the same need):

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| `nix-config-dns-records` | Forgejo account `keymaker` (`forgejo admin user generate-access-token` in the `forgejo` pod, scope `write:repository`) | OpenBao `kv/shared/forgejo-nix-config-dns-records#token`, and the repository's Actions secret `DNS_RECORDS_TOKEN` | the DNS records step of nix-config's `Flake check` workflow |

Any workflow on a pull request's branch can read an Actions secret, so the account must be a writer here, never an admin: an admin's
token could turn off `main`'s protection.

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
