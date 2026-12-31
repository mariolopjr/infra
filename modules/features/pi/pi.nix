# pi coding agent. ~/.pi/agent stays mutable: pi writes sessions, auth and settings.json there.
{ inputs, ... }:
let
  # From nixpkgs master for the same reason as claude-code (see claude.nix).
  overlay.nixpkgs.overlays = [
    (final: _: {
      pi-coding-agent =
        final.callPackage "${inputs.nixpkgs-master}/pkgs/by-name/pi/pi-coding-agent/package.nix"
          { };
    })
  ];
in
{
  den.default.nixos = overlay;
  den.default.darwin = overlay;

  den.aspects.pi.provides.to-users.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      json = pkgs.formats.json { };
      mergeSettings = pkgs.writeShellApplication {
        name = "pi-settings";
        runtimeInputs = [ pkgs.jq ];
        text = builtins.readFile ../claude/activate-settings.sh;
      };
    in
    {
      options.pi = {
        settings = lib.mkOption {
          inherit (json) type;
          description = "Top-level keys merged into ~/.pi/agent/settings.json on activation.";
        };
        models = lib.mkOption {
          inherit (json) type;
          default = { };
          description = "~/.pi/agent/models.json.";
        };
      };

      config = {
        home.packages = [ pkgs.pi-coding-agent ];
        home.file.".pi/agent/models.json".source = json.generate "pi-models.json" config.pi.models;
        home.activation.piSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${lib.getExe mergeSettings} ${json.generate "pi-settings.json" config.pi.settings} ~/.pi/agent/settings.json
        '';
      };
    };
}
