# Binary cache

Builds of the hosts' system closures are pushed to a Nix binary cache, and the hosts and CI read
from it before building anything themselves.

## What it is

- Server: niks3 in the home cluster, `https://niks3.greyrock.io` (internal network only; the VPSs
  reach it over their WireGuard tunnels, [servers](servers/README.md#builds-and-the-binary-cache)). Objects
  live in the bucket `niks3-cache` of Garage on the NAS (`https://s3.greyrock.io`, [nas](servers/nas.md#garages-setup)); the server signs them with the key `nix-cache-1`.
- Public key (not secret): `nix-cache-1:m/5YtOVRteRxabEaud00zjL6Te1XC3NoQI1Gl0Ke1iI=`.
- Reading needs no credentials. Pushing needs a token with the `write` scope.
- Deployment, credentials and garbage collection are documented with the cluster configuration, not
  here.

## Where it is used

- Hosts: `nixos/global.nix` adds the server as an extra substituter with the public key, and sets
  `fallback = true`. If the server is unreachable Nix gives up on it after the connect timeout
  (observed: 15 s, then the cache is skipped for a minute) and uses its other caches; `fallback` makes a download that fails midway build locally
  instead of failing the build.
- The VPSs (`nixos/modules/wg-home.nix`) ask cache.nixos.org first and niks3 only for what it lacks (`?priority=50`), because they
  reach niks3 through the tunnel home. Measured on resolver-01 on 2026-12-23 with the kernel: 51 MB/s from cache.nixos.org,
  0.7 MB/s from niks3.
- CI: the `Flake check` job (`.forgejo/workflows/flake-check.yaml`, which runs `scripts/ci-flake.sh`) builds every host's
  system closure (every name in `nixosConfigurations`) and every package in the flake's `packages`, in one `nix build`,
  so a package no host uses yet is cached too, with the cache as an extra substituter when a
  pull request changes what the build reads, then pushes them all, so each machine's comin mostly downloads.
  A pull request that changes only Markdown skips the evaluation and the builds.
  `scripts/flake-build.sh` does both; the push runs only in a job that has an OIDC token. The job runs on the `nix` runner
  label (defined in the home-ops repository), one at a time, capped at 8 cores and 2 parallel builds. The label keeps Docker's data, and with it the
  `nix-store` and `nix-cache` volumes, on one persistent claim (home-ops `forgejo-runner` README), so a job fetches and
  builds only what changed since the last one; the first job after the claim is created or deleted runs cold (a one-file
  change took 6 min 33 s cold: 34 GiB fetched, 711 derivations built). The workflow's `NIX_CONFIG` sets `min-free` and
  `max-free`, so Nix collects garbage on its own as the store fills. If the store breaks (a job killed mid-write), delete
  the claim; the next job starts cold.

CI jobs cannot reach the internal gateway behind `niks3.greyrock.io`, so the workflow points
`NIKS3_SERVER_URL` at the in-cluster Service (`http://niks3.dev.svc.cluster.local`); the token audience stays the
public URL. The runner's network policy allows this (the niks3 pods and Garage's S3 endpoint on the NAS that
receives uploads); a job that cannot reach them prints a timeout and builds without the cache.

The URL and public key are written in two places, `scripts/cache.env` and `nixos/global.nix`.
Change them together.

## How CI authenticates

The workflow sets `enable-openid-connect: true`, so the job can request a short-lived Forgejo ID
token. `scripts/niks3-oidc-token.sh` requests one with the cache URL as audience and hands it to
`niks3 push`. The server accepts tokens from the issuer `https://git.greyrock.io/api/actions` whose
`repository` claim is `greyrock-labs/nix-config`, and grants only the `write` scope (no garbage
collection, no deleting). No credential is stored in this repository or in Forgejo.

The script logs the token's non-secret claims (`iss`, `aud`, `sub`, `repository`,
`repository_owner`) to the job log. If a push is rejected, compare those with the provider's
`bound_claims` on the server.

## Running it locally

`scripts/flake-build.sh [host...]` (every host and every package when none is named) builds without pushing (a local shell has no OIDC token). The
`nix-store` volume used by `scripts/nix-in-container.sh` keeps downloads between runs, and the `nix-cache` volume keeps
Nix's git cache, so flake inputs are unpacked once.
