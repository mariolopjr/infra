{ inputs, lib, ... }:
let
  shared = import ../_caches.nix;
  caches = {
    extra-substituters = shared.substituters;
    extra-trusted-public-keys = shared.keys;
  };
in
{
  # no follows: keeps FlakeHub cache hits
  flake-file.inputs.determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/3";

  den.default.nixos = {
    imports = [ inputs.determinate.nixosModules.default ];
    nix.settings = caches // {
      trusted-users = [ "@wheel" ];
      eval-cores = 0;
      download-buffer-size = 256 * 1024 * 1024; # 256 MiB
    };
    nixpkgs.config.allowUnfree = true;
    programs.nh = {
      enable = true;
      clean = {
        enable = true;
        extraArgs = "--keep 20 --keep-since 14d"; # 20 matches limine's maxGenerations
      };
    };
    documentation.nixos.enable = false; # skips rebuilding the options manual on module changes
  };

  den.default.darwin = {
    imports = [ inputs.determinate.darwinModules.default ];
    nixpkgs.config.allowUnfree = true;
    determinateNix = {
      enable = true;
      customSettings = {
        # Plain, not extra-*: the linux builder writes plain substituters after extra-* and resets them
        substituters = shared.substituters;
        trusted-public-keys = shared.keys;
        trusted-users = [ "@admin" ];
        eval-cores = lib.mkDefault 0;
        use-case-hack = lib.mkDefault false; # store is case-sensitive APFS (installer's --extra-conf)
      };
    };
    # nix.gc needs nix.enable, which determinate turns off; same 14d window as nh clean on nixos
    launchd.daemons.nix-gc = {
      command = "/nix/var/nix/profiles/default/bin/nix-collect-garbage --delete-older-than 14d";
      serviceConfig.StartCalendarInterval = [
        {
          Weekday = 0;
          Hour = 3;
          Minute = 0;
        }
      ];
    };
  };
}
