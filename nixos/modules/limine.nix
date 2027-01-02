{
  config,
  lib,
  inputs,
  ...
}:
let
  cfg = config.mySystem.boot;
in
{
  options.mySystem.boot.limine.enable = lib.mkOption {
    type = lib.types.bool;
    default = config.mySystem.traits.desktop;
    defaultText = lib.literalExpression "config.mySystem.traits.desktop";
    description = "Limine instead of systemd-boot, for its looks.";
  };
  options.mySystem.boot.limine.windowsEsp = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "62bed647-8ec0-4cf1-afa5-5283f4406fa7";
    description = ''
      Partition UUID (`lsblk -o NAME,PARTUUID`) of the EFI system partition Windows made for itself, for a Windows entry in
      Limine's menu. Limine starts Windows from there, so nothing is copied to the NixOS partition.
    '';
  };

  # Limine lists the generations of the system profile and those of comin's own profile, the second as a group of its own.
  # The first entry is always the system installed last. Secure Boot for it is in ./secure-boot.nix.
  config = lib.mkIf (cfg.enable && cfg.limine.enable) {
    boot.loader.limine = {
      enable = true;
      # comin adds a generation for every deployment (nixos/modules/comin.nix); each brings its kernel and initrd to the ESP
      # when they changed.
      maxGenerations = 10;
      # Catppuccin Mocha with the mauve accent. Its background is a plain colour, so NixOS' default wallpaper goes.
      extraConfig = lib.fileContents "${inputs.catppuccin-limine}/themes/mocha/catppuccin-mocha-mauve.conf";
      style.wallpapers = [ ];
      extraEntries = lib.optionalString (cfg.limine.windowsEsp != null) ''
        /Windows
          protocol: efi
          path: guid(${cfg.limine.windowsEsp}):/EFI/Microsoft/Boot/bootmgfw.efi
      '';
    };
  };
}
