{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.geoBlock;
  set = "countries-blocked";
  # The ipset's parameters; the refresh builds a temporary set with the same ones and swaps it in.
  setParams = "hash:net family inet hashsize 16384 maxelem 131072";
in
{
  # Drops every packet from the networks of a list of countries, as home-ops' geo-block timer did on the VPSs
  # (ansible/<host>/templates/update-country-blocks.sh.j2). The NixOS firewall creates the set and the drop rule on
  # every start and reload; geo-block.service fills the set from ipdeny.com's zone files at boot and every Sunday, and
  # keeps the last downloaded files, so a failed download leaves the previous list in place.
  options.mySystem.traits.geoBlock = lib.mkEnableOption "dropping traffic from a list of countries (ipset)";

  options.mySystem.geoBlock.countries = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [
      "RU"
      "IL"
      "IR"
      "CN"
      "KP"
      "BY"
      "CU"
    ];
    description = "ISO 3166 country codes whose networks are dropped.";
  };

  config = lib.mkIf config.mySystem.traits.geoBlock {
    # First in the input chain, before the accept for established connections, as the Fedora script inserted its
    # chain at the top of INPUT. The host forwards nothing, so INPUT alone covers it.
    networking.firewall.extraPackages = [ pkgs.ipset ];
    networking.firewall.extraCommands = ''
      ipset create -exist ${set} ${setParams}
      iptables -I nixos-fw 1 -m set --match-set ${set} src -j DROP
    '';

    systemd.services.geo-block = {
      description = "Refresh the GeoIP country blocks";
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "firewall.service"
      ];
      path = [
        pkgs.curl
        pkgs.ipset
      ];
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "geo-block";
      };
      script = ''
        set -u
        zones=$STATE_DIRECTORY
        for country in ${lib.toLower (lib.concatStringsSep " " cfg.countries)}; do
          if curl -sf --max-time 60 "https://www.ipdeny.com/ipblocks/data/countries/$country.zone" -o "$zones/$country.zone.new"; then
            mv "$zones/$country.zone.new" "$zones/$country.zone"
            echo "$country: $(wc -l < "$zones/$country.zone") networks"
          else
            rm -f "$zones/$country.zone.new"
            echo "$country: download failed, keeping the previous list" >&2
          fi
        done

        ipset create -exist ${set} ${setParams}
        # A run that died before the swap leaves the temporary set behind.
        ipset destroy ${set}-tmp 2>/dev/null || true
        ipset create ${set}-tmp ${setParams}
        for country in ${lib.toLower (lib.concatStringsSep " " cfg.countries)}; do
          f=$zones/$country.zone
          [ -e "$f" ] || continue
          sed 's/^/add ${set}-tmp /' "$f" | ipset restore -exist
        done
        ipset swap ${set}-tmp ${set}
        ipset destroy ${set}-tmp
        echo "${set}: $(ipset list ${set} -terse | sed -n 's/^Number of entries: //p') entries"
      '';
    };

    systemd.timers.geo-block = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnCalendar = "Sun *-*-* 03:00:00";
        Persistent = true;
      };
    };
  };
}
