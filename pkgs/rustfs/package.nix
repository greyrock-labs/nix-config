# RustFS (https://rustfs.com), the S3 service for the NAS (docs/servers/nas-rustfs.md): the recipe of the flake's `nixpkgs`
# (unstable; the servers' release is older) plus the fix for the login through Pocket ID. 1.1.0 drops the cookie
# `rustfs_oidc_state` from its redirect, so every OIDC login fails.
#
# To update: nothing by hand. When `nixpkgs` moves to a release that has the fix, the patch no longer applies and the build
# fails: remove the patch, then this file if nothing else is left in it.
{ rustfs }:

rustfs.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [
    # https://github.com/rustfs/rustfs/pull/10670, commit 78e86a8732352fb38a7236f16127ac3a847f6e16
    ./oidc-state-cookie.patch
  ];
})
