{ config, lib, ... }:
let
  cfg = config.mySystem;
in
{
  options.mySystem.faceUnlock.camera = lib.mkOption {
    type = lib.types.strMatching "usb:[0-9a-f]{4}:[0-9a-f]{4}";
    example = "usb:17ef:482f";
    description = ''
      The webcam, by USB vendor and product id (`lsusb`). It needs an infrared sensor beside the colour one (a Windows Hello
      camera): gaze finds both under this id and wants a match from each.
    '';
  };

  # Face unlock with gaze (https://gaze.gundulabs.com) for the Plasma lock screen, the login screen and polkit prompts (such as
  # the 1Password unlock). The face is tried first; the password, and on a machine with a reader the fingerprint except at the
  # login screen, stay as fallbacks. Faces are enrolled per user with `gaze add-face`, and stored in /var/lib/gaze encrypted with a key sealed in the
  # TPM.
  config = lib.mkIf cfg.traits.faceUnlock {
    services.gaze = {
      enable = true;
      kde = {
        # The lock screen starts looking by itself, and System Settings gets a page for managing faces.
        lockScreen = true;
        # The login screen looks only after Enter on the empty password field.
        loginScreen = true;
        # A face gives KDE Wallet no password, so gaze hands it the one stored with `gaze keyring --kwallet`, encrypted with the
        # TPM. The fingerprint has no such store, which is why `login` goes without it (security.nix).
        unlockKwallet = true;
      };
      # Not sudo: it never asks on the desktops, and gaze's rule would get the same order as the one that skips the
      # fingerprint over SSH, which jumps over exactly one rule.
      pam.defaultServices = [ "polkit-1" ];

      # /etc/gaze/config.toml comes from here only; the settings part of the System Settings page cannot save.
      mutableConfig = false;
      settings = {
        # The larger models and a stricter threshold. Colour and infrared must both match; infrared alone is enough only when
        # the room is dark or another program has the colour camera.
        security.level = "high";
        cameras = {
          rgb = cfg.faceUnlock.camera;
          ir = cfg.faceUnlock.camera;
        };
        # Without a delay the screen unlocks again at once when it is locked by hand from in front of the camera.
        auth.start_delay_ms = 3000;
        # What kde.unlockKwallet needs; the other two are gaze's defaults.
        storage.unlock_kwallet = true;
        storage.encrypt_templates = true;
        liveness.enabled = true;
      };
    };
    security.tpm2.enable = true;
  };
}
