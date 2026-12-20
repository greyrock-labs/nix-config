function bao-login --description 'Log in to OpenBao as the owner (OIDC, browser) and show the token lifetime'
    # Same login as .chezmoiscripts/run_before_0-openbao-login.sh, but always a new token
    set -lx BAO_ADDR https://bao.greyrock.io:443
    bao login -no-print -method=oidc role=owner-cli callbackmode=direct; or return
    bao token lookup | string match -r '^(display_name|policies|ttl)\s.*'
end
