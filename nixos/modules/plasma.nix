{ config, lib, ... }:
let
  cfg = config.mySystem.desktop.plasma;
in
{
  options.mySystem.desktop.plasma.enable = lib.mkEnableOption "KDE Plasma 6 on Wayland";

  config = lib.mkIf cfg.enable {
    services.desktopManager.plasma6.enable = true;
    # Plasma Login Manager, as on the current install
    services.displayManager.plasma-login-manager.enable = true;
  };
}
