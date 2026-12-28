{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.desktop.plasma;

  # Only while the login screen is what the machine shows: one left behind a session gets no input and looks idle.
  suspend = pkgs.writeShellApplication {
    name = "login-screen-suspend";
    runtimeInputs = [ config.systemd.package ];
    text = ''
      session="$(loginctl show-seat seat0 --property=ActiveSession --value)"
      class="$(loginctl show-session "$session" --property=Class --value)"
      if [ "$class" != greeter ]; then
        echo "not suspending: the active session is a $class session"
        exit 0
      fi
      systemctl suspend
    '';
  };
in
{
  options.mySystem.desktop.plasma.enable = lib.mkEnableOption "KDE Plasma 6 on Wayland";

  config = lib.mkIf cfg.enable {
    services.desktopManager.plasma6.enable = true;
    # Plasma Login Manager, as on the current install
    services.displayManager.plasma-login-manager.enable = true;

    # KDE's power management runs only in a user's session, so after a boot nobody logs in to, the machine stayed awake.
    systemd.user.services.login-screen-suspend = {
      description = "Suspend after an hour without input at the login screen";
      wantedBy = [ "plasma-login-wayland.target" ];
      partOf = [ "plasma-login-wayland.target" ];
      after = [ "plasma-login-kwin_wayland.service" ];
      # swayidle starts its commands with sh
      path = [ pkgs.bash ];
      serviceConfig = {
        # It reports idle once per input. The restart begins a new hour after a wake without any (wake-on-LAN).
        ExecStart = lib.escapeShellArgs [
          (lib.getExe pkgs.swayidle)
          "-w"
          "timeout"
          "3600"
          (lib.getExe suspend)
          "after-resume"
          "${config.systemd.package}/bin/systemctl --user --no-block restart login-screen-suspend.service"
        ];
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
