# dexd-technitium (https://git.greyrock.io/greyrock-labs/dexd-technitium): publishes DNS records in Technitium for the
# Traefik routers and Docker containers of the host it runs on. Not in nixpkgs; the dns hosts and the resolvers will run
# it (docs/servers/README.md).
#
# To update: Renovate bumps `version` (forgejo-tags, the regex manager in .renovaterc.json5). The two hashes are derived,
# so Renovate cannot fill them in. Put lib.fakeHash in `hash`, build (scripts/flake-build.sh builds every package), and
# copy the hash the error prints; then do the same for `vendorHash`, which changes only when go.sum does.
{
  lib,
  buildGoModule,
  fetchFromGitea,
}:

buildGoModule (finalAttrs: {
  pname = "dexd-technitium";
  # renovate: datasource=forgejo-tags depName=greyrock-labs/dexd-technitium registryUrl=https://git.greyrock.io
  version = "2.0.1";

  src = fetchFromGitea {
    domain = "git.greyrock.io";
    owner = "greyrock-labs";
    repo = "dexd-technitium";
    rev = "v${finalAttrs.version}";
    hash = "sha256-PkGBNo4GqPpOu4KgjM4GYexcyWuavztD64CkM0rwUSc=";
  };

  vendorHash = "sha256-qaDcJ8WrOd5meTixYfyx6uK+sH7a5nhriFVzwhRgiU0=";

  # Renovate in dexd-technitium moves go.mod's `go` directive to the newest Go patch release (mise builds the image
  # with it), and nixpkgs' Go lags upstream by days to weeks; with GOTOOLCHAIN=local the build then stops with
  # "go.mod requires go >= X.Y.Z". Lower the directive to its minor release, which every patch of that minor
  # satisfies. A newer minor than nixpkgs' Go still fails, which is wanted: that can need language changes.
  postPatch = ''
    sed -i -E 's/^go ([0-9]+\.[0-9]+)\.[0-9]+$/go \1/' go.mod
  '';

  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
    "-X main.Version=${finalAttrs.version}"
  ];

  meta = {
    description = "Publishes DNS records in Technitium for Traefik routers and Docker containers";
    homepage = "https://git.greyrock.io/greyrock-labs/dexd-technitium";
    license = lib.licenses.mit;
    mainProgram = "dexd-technitium";
    platforms = lib.platforms.linux;
  };
})
