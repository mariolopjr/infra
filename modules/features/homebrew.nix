# Homebrew for casks and App Store apps that are unavailble in nixpkgs.
{ inputs, ... }:
{
  flake-file.inputs = {
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
    homebrew-notproton = {
      url = "github:NotProtonNot/homebrew-NotProton";
      flake = false;
    };
  };

  den.aspects.homebrew.darwin =
    { config, ... }:
    {
      imports = [ inputs.nix-homebrew.darwinModules.nix-homebrew ];
      nix-homebrew = {
        enable = true;
        user = config.system.primaryUser;
        autoMigrate = true; # adopts the existing /opt/homebrew
        mutableTaps = false;
        taps."notprotonnot/homebrew-notproton" = inputs.homebrew-notproton;
        trust.taps = [ "notprotonnot/notproton" ];
      };
      homebrew = {
        enable = true;
        taps = builtins.attrNames config.nix-homebrew.taps; # else cleanup untaps them
        onActivation.cleanup = "zap";
      };
    };
}
