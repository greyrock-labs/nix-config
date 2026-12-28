{
  lib,
  pkgs,
  inputs,
  traits,
  ...
}:
{
  # Discord's two clients, each with its own trait, installed and started at login where the trait is set.
  config = lib.mkMerge [
    (lib.mkIf traits.discord {
      home.packages = [ pkgs.discord ];
      myHome.autostart.discord = {
        name = "Discord";
        icon = "discord";
        exec = "discord";
      };
    })
    # The Rust client; early access needs Nitro. Kept current by Renovate, because its builds expire (pkgs/discord-phoenix).
    (lib.mkIf traits.discordPhoenix {
      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.discord-phoenix ];
      myHome.autostart.discord-phoenix = {
        name = "Discord Phoenix";
        icon = "com.discord.libdiscord";
        exec = "discord-phoenix";
      };
    })
  ];
}
