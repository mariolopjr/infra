# Karabiner-Elements
{
  den.aspects.karabiner = {
    darwin.homebrew.casks = [ "karabiner-elements" ];
    provides.to-users.homeManager =
      { lib, ... }:
      {
        home.activation.karabiner = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run install -Dm644 ${./karabiner.json} "$HOME/.config/karabiner/karabiner.json"
        '';
      };
  };
}
