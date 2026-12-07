# Steam with Proton-GE, gamemode and gamescope. Its whole folder, ~/.local/share/Steam (client,
# default library, Proton prefixes, shader cache), is the @games subvolume on the main disk, so
# installs and updates stay out of the snapper-snapshotted /persist. Second library: /data/games.
{
  den.aspects.gaming.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      programs.steam = {
        enable = true;
        extraCompatPackages = [ pkgs.proton-ge-bin ];
        localNetworkGameTransfers.openFirewall = true;
        remotePlay.openFirewall = true;
      };

      # Remote Play host: Steam's game mode UI in a display-less gamescope, up at boot without a
      # login (linger, from rex) so the monitor keeps the password greeter. A local desktop login
      # stops it (one Steam per user) and logging out starts it again.
      systemd.user.services.steam-headless = {
        description = "Steam game mode in headless gamescope for Remote Play";
        wantedBy = [ "default.target" ];
        conflicts = [ "graphical-session.target" ];
        unitConfig.ConditionUser = "mario";
        environment = {
          MANGOHUD = "1"; # hidden until Shift_R+F12, see MangoHud.conf
          # Steam's runtime imports GBM backends from here; it misses NixOS's path on its own,
          # and Remote Play capture then fails with "Couldn't create GBM device"
          GBM_BACKENDS_PATH = "/run/opengl-driver/lib/gbm";
        };
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = 5;
          # Fixed output size: Remote Play clients scale it. Tune to the main client's screen.
          ExecStart = "/run/wrappers/bin/gamescope --backend headless -W 3840 -H 2160 -r 120 -e -- ${config.programs.steam.package}/bin/steam -gamepadui";
        };
      };
      # Stops with the desktop session; its stop action brings the headless Steam back
      systemd.user.services.steam-headless-resume = {
        description = "Restart headless Steam after a desktop logout";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        unitConfig.ConditionUser = "mario";
        restartIfChanged = false; # a deploy restart would run ExecStop and end a desk session
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/true";
          ExecStop = "${pkgs.systemd}/bin/systemctl --user start --no-block steam-headless.service";
        };
      };
      programs.gamemode.enable = true; # launch option: gamemoderun %command%
      programs.gamescope = {
        enable = true;
        capSysNice = true;
      };

      environment.systemPackages = [ pkgs.mangohud ];

      disko.devices.disk.main.content.partitions.root.content.content.subvolumes."@games" = {
        mountpoint = "/home/mario/.local/share/Steam";
        # Same compress level as the other subvolumes (it is filesystem-wide). The
        # games-nocompress service turns it off for this tree.
        mountOptions = [
          "compress=zstd:1"
          "noatime"
        ];
      };

      # Ensure game files are not compressed
      systemd.services.games-nocompress = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-tmpfiles-setup.service" ];
        unitConfig.RequiresMountsFor = [
          "/home/mario/.local/share/Steam"
          "/data/games"
        ];
        serviceConfig.Type = "oneshot";
        script = ''
          ${pkgs.btrfs-progs}/bin/btrfs property set /home/mario/.local/share/Steam compression none
          ${pkgs.btrfs-progs}/bin/btrfs property set /data/games compression none
        '';
      };

      systemd.tmpfiles.settings.steam-libraries =
        lib.genAttrs
          [
            "/data/games"
            "/home/mario/.local/share/Steam"
          ]
          (_: {
            d = {
              user = "mario";
              group = "users";
              mode = "0755";
            };
          });

      # Ensure only the RTX 5080 displays. Hidden at start, Shift_R+F12 toggles it.
      home-manager.users.mario.xdg.configFile."MangoHud/MangoHud.conf".text = ''
        no_display
        preset=4,-1,0,1,2,3
        pci_dev=0000:01:00.0
        gpu_text=RTX 5080
      '';
    };
}
