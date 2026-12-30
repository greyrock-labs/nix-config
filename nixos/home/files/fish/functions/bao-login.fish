function bao-login --description 'Log in to OpenBao as the owner (OIDC, browser) unless the stored login is still good; --force always logs in'
    argparse f/force -- $argv; or return

    # Empty, so every `bao` below uses the owner's stored login in ~/.vault-token, never a token from the environment
    set -lx BAO_TOKEN

    # Keep the stored login while it has the owner policy itself and at least 5 minutes left. The lookup contains the
    # token, so only these three fields leave the pipe.
    if not set -q _flag_force
        bao token lookup -format=json 2>/dev/null | jq -er '
            .data | select((.policies | index("owner")) and .ttl >= 300)
            | "display_name        \(.display_name)",
              "policies            [\(.policies | join(" "))]",
              "ttl                 \(.ttl / 3600 | floor)h\(.ttl % 3600 / 60 | floor)m"'
        and return
    end

    bao login -no-print -method=oidc role=owner-cli callbackmode=direct; or return
    bao token lookup | string match -r '^(?:display_name|policies|ttl)\s.*'
end
