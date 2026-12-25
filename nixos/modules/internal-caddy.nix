{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.internalCaddy;
  host = config.networking.hostName;
  secrets = config.mySystem.openbaoAgent.secrets;
  domain = "greyrock.io";

  site =
    name: s:
    let
      matcher = lib.replaceStrings [ "-" ] [ "_" ] name;
    in
    ''
      @${matcher} {
        host ${name}.${domain}
        ${lib.optionalString (s.path != null) "path ${s.path}"}
      }
      handle @${matcher} {
        reverse_proxy ${s.upstream}
      }
    '';
in
{
  # Caddy for a host's internal web pages, as <name>.greyrock.io on one address: the resolvers, the dns hosts and the
  # NAS. One *.greyrock.io certificate from Google Trust Services (DNS challenge at Cloudflare, through the
  # plugin in pkgs/caddy-cloudflare). TLS 1.3 only, hybrid post-quantum key exchange first, as Traefik had it on Fedora;
  # HTTP/1.1 and HTTP/2 only (UDP 443 is not open). Any other name or path is aborted. Caddy keeps its ACME account and
  # certificate in /var/lib/caddy. A module sets its own sites, and each name's DNS record follows
  # (mySystem.dnsRecords, docs/dns-records.md); the firewall is the module's job.
  # public-edge and fluxer have their own Caddy: they serve the public.
  options.mySystem.internalCaddy = {
    enable = lib.mkEnableOption "Caddy for the host's internal pages under greyrock.io";
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.23";
      description = "The address Caddy listens on.";
    };
    redirectHttp = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to listen on port 80 and redirect to HTTPS.";
    };
    sites = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            upstream = lib.mkOption {
              type = lib.types.str;
              example = "127.0.0.1:5380";
              description = "Address and port of the service.";
            };
            path = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "/hook";
              description = "The only path served; null serves all.";
            };
            dns = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether home DNS points the name at `address` (mySystem.dnsRecords).";
            };
          };
        }
      );
      default = { };
      description = "What is served, by the name's first label (`dns-01` is https://dns-01.greyrock.io).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.mySystem.traits.openbaoAgent;
        message = "mySystem.internalCaddy reads its credentials from OpenBao: set mySystem.traits.openbaoAgent.";
      }
    ];

    mySystem.dnsRecords = lib.mapAttrs (_: _: { inherit (cfg) address; }) (
      lib.filterAttrs (_: s: s.dns) cfg.sites
    );

    services.caddy = {
      enable = true;
      package = pkgs.callPackage ../../pkgs/caddy-cloudflare/package.nix { };
      environmentFile = secrets.caddy-env.path;
      email = "acme@greyrock.io";
      acmeCA = "https://dv.acme-v02.api.pki.goog/directory";
      # The EAB key binds to the first ACME account registered with it, so each host has its own (secret caddy-env).
      globalConfig = ''
        acme_eab {
          key_id {$GTS_EAB_KID}
          mac_key {$GTS_EAB_HMAC}
        }
        key_type p384
        default_bind ${cfg.address}
        ${lib.optionalString (!cfg.redirectHttp) "auto_https disable_redirects"}
        servers {
          protocols h1 h2
        }
      '';
      extraConfig = ''
        *.${domain} {
          tls {
            dns cloudflare {$CF_DNS_API_TOKEN}
            resolvers 1.1.1.1 8.8.8.8
            protocols tls1.3
            curves x25519mlkem768 x25519 secp256r1
          }

          ${lib.concatStrings (lib.mapAttrsToList site cfg.sites)}
          handle {
            abort
          }
        }
      '';
    };

    # Read by systemd (EnvironmentFile), so root-only. The host's own Cloudflare token (Zone DNS edit on greyrock.io) and a
    # Google Trust Services EAB key that no other ACME account has used, both under kv/hosts/<host>/, which the host's
    # policy host-<host> allows.
    mySystem.openbaoAgent.secrets.caddy-env = {
      template = ''
        CF_DNS_API_TOKEN={{ with secret "kv/data/hosts/${host}/cloudflare-caddy" }}{{ .Data.data.password }}{{ end }}
        {{ with secret "kv/data/hosts/${host}/google-trust-services-eab-caddy" }}GTS_EAB_KID={{ .Data.data.kid }}
        GTS_EAB_HMAC={{ .Data.data.hmac }}{{ end }}
      '';
      units = [ "caddy.service" ];
    };
  };
}
