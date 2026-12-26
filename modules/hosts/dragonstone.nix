# MacBook Pro M1 Pro
{ den, ... }:
{
  den.hosts.aarch64-darwin.dragonstone.users.mario = { };

  den.aspects.dragonstone = {
    includes = [
      den.aspects.workstation
      den.aspects.mario-keys
      den.aspects.rex
      den.aspects.homebrew
      den.aspects.karabiner
    ];
    darwin =
      { pkgs, lib, ... }:
      let
        # Direct download, not the App Store build. Bump: curl -X POST "https://ia.net/download?type=writer&code=writer-download&start=1"
        iaWriter = pkgs.stdenvNoCC.mkDerivation {
          pname = "ia-writer";
          version = "8.3.1";
          src = pkgs.fetchurl {
            url = "https://files.ia.net/writer/release/iA-Writer-8.3.1-83011.zip";
            hash = "sha256-bB6cahPk3hignHdSBQUUSRER+yrLUw3/9eUhKxslcFg=";
          };
          nativeBuildInputs = [ pkgs.unzip ];
          sourceRoot = "iA Writer.app";
          dontFixup = true; # any byte change breaks the code signature
          installPhase = ''
            mkdir -p "$out/Applications/iA Writer.app"
            cp -R . "$out/Applications/iA Writer.app"
          '';
        };
      in
      {
        nixpkgs.hostPlatform = "aarch64-darwin";
        # One subagent per performance core: several sessions run at once on this M1 Pro
        home-manager.users.mario.claude.settings.env.CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS = "8";
        # Nix controls when to update
        home-manager.users.mario.targets.darwin.defaults."pro.writer.mac".SUEnableAutomaticChecks = false;
        environment.systemPackages = with pkgs; [
          container
          discord
          iaWriter
          obsidian
          syncthing-macos
        ];
        homebrew.casks = [
          "adobe-digital-editions"
          "alfred"
          "calibre" # nixpkgs build is broken on darwin
          "carbon-copy-cloner"
          "crossover" # NotProton copies it from /Applications
          "little-snitch"
          "micro-snitch"
          "motu-m-series"
          "notprotonnot/notproton/notproton"
          "nvidia-geforce-now"
          "quicken"
          "reaper" # nixpkgs darwin build fails to unpack the dmg
          "rectangle-pro"
          "steam"
          "zwift"
        ];
        homebrew.masApps = {
          Amphetamine = 937984704;
          GoodLinks = 1474335294;
          Keynote = 361285480;
          Mela = 1568924476;
          MusicBox = 1614730313;
          Numbers = 361304891;
          Pages = 361309726;
          PCalc = 403504866;
          Photomator = 1444636541;
          "StopTheMadness Pro" = 6471380298;
          "uBlock Origin Lite" = 6745342698;
          "Windows App" = 1295203466;
          Xcode = 497799835;
        };
        determinateNix.nixosVmBasedLinuxBuilder = {
          enable = true;
          config.virtualisation = {
            cores = 6;
            darwin-builder.memorySize = 12 * 1024;
            darwin-builder.diskSize = 100 * 1024;
          };
        };
        # Started on demand by scripts/with-builder.sh instead of holding its RAM all the time
        launchd.daemons.nixos-vm-based-linux-builder.serviceConfig = {
          KeepAlive = lib.mkForce false;
          RunAtLoad = lib.mkForce false;
        };
        services.openssh = {
          enable = true;
          extraConfig = ''
            PasswordAuthentication no
            KbdInteractiveAuthentication no
            PermitRootLogin no
          '';
        };
      };
  };
}
