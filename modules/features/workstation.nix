# Packages for non-server, non-handheld systems
{ den, inputs, ... }:
{
  flake-file.inputs.luciole = {
    url = "github:noctalia-dev/luciole"; # no releases yet
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.workstation = {
    includes = [ den.aspects.dev ];
    os =
      { pkgs, ... }:
      {
        environment.systemPackages = [ pkgs.ncdu ];
        fonts.packages = [ pkgs.nerd-fonts.jetbrains-mono ];
      };
    nixos =
      { pkgs, ... }:
      {
        imports = [ inputs.luciole.nixosModules.default ];
        programs.luciole.enable = true;
        services.gvfs.enable = true; # trash, drives, sftp/smb; luciole's module leaves it off
        xdg.mime.defaultApplications."inode/directory" = "dev.noctalia.luciole.desktop";
        environment.systemPackages = [
          pkgs.btrfs-assistant # GUI for the /persist snapper snapshots
        ];
      };
    darwin =
      { pkgs, ... }:
      {
        environment.systemPackages = [ pkgs.rsync ]; # NixOS ships it by default
      };
  };
}
