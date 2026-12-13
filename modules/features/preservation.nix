# Ephemeral root: state named here is bind-mounted from /persist (snapshotted) by static systemd
# mount units and tmpfiles. `preservation` is the core every ephemeral host includes. `disks`
# adds the tmpfs /home state and /cache (not snapshotted).
{ inputs, den, ... }:
{
  flake-file.inputs.preservation.url = "github:nix-community/preservation";

  den.aspects.preservation.nixos =
    { config, lib, ... }:
    {
      imports = [ inputs.preservation.nixosModules.default ];
      fileSystems."/persist".neededForBoot = true;

      preservation = {
        enable = true;
        preserveAt."/persist" = {
          files = [
            {
              file = "/etc/machine-id";
              inInitrd = true;
              how = "symlink";
              configureParent = true;
            }
          ]
          # Every host key sshd generates, with its .pub (keygen skips the pair if the private key exists).
          ++ lib.concatMap (
            k:
            map
              (file: {
                inherit file;
                how = "symlink";
                configureParent = true;
              })
              [
                k.path
                "${k.path}.pub"
              ]
          ) config.services.openssh.hostKeys;
          directories = [
            {
              directory = "/var/lib/nixos"; # uid/gid allocations
              inInitrd = true;
            }
            "/var/lib/systemd" # timers, linger, random-seed, coredumps
            "/etc/NetworkManager/system-connections"
            "/var/lib/NetworkManager"
          ];
        };
      };

      services.snapper.configs.persist = {
        SUBVOLUME = "/persist";
        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;
      };
      security.sudo.extraConfig = "Defaults lecture = never";
      # Fresh /persist (SD image) has no machine-id: "uninitialized" makes systemd generate one as
      # first boot, and commit writes it through to /persist. Existing ids are left as they are.
      boot.initrd.systemd.tmpfiles.settings.preservation."/sysroot/persist/etc/machine-id".f = {
        argument = "uninitialized";
      };
      systemd.services.systemd-machine-id-commit = {
        unitConfig.ConditionPathIsMountPoint = [
          ""
          "/persist/etc/machine-id"
        ];
        serviceConfig.ExecStart = [
          ""
          "${config.systemd.package}/bin/systemd-machine-id-setup --commit --root /persist"
        ];
      };

      # /etc/shadow is ephemeral, so passwords come from a hash the installer writes.
      users.mutableUsers = false;
      users.users.mario.hashedPasswordFile = "/persist/passwords/mario";
    };

  den.aspects.disks = {
    includes = [ den.aspects.preservation ];
    nixos =
      let
        mario = {
          directories = [
            ".config/infra"
            {
              directory = ".ssh";
              mode = "0700";
            }
            ".config/gh"
            ".claude"
            ".local/share/nvim" # snacks scratch buffers
            ".local/state/nvim" # undo, shada
            ".local/share/zoxide"
            ".local/share/direnv" # allow list
            ".local/state/wireplumber" # volumes, default devices
            ".local/state/rex" # host-id, server snapshots
            "code"
            "Documents"
            "Downloads"
            "Music"
            "Pictures"
            "Videos"
          ];
          # Symlinks: replacing a bind-mounted file by rename fails (EBUSY). Claude writes through the link.
          files =
            map
              (file: {
                inherit file;
                how = "symlink";
              })
              [
                ".claude.json"
                ".config/nushell/history.txt"
              ];
        };
        cached = [
          ".cache"
          ".cargo"
          "go"
          ".npm"
          ".local/share/containers" # podman images
          ".local/share/uv" # uv-managed pythons
        ];
      in
      {
        preservation = {
          preserveAt."/persist" = {
            directories = [
              "/var/lib/bluetooth"
              "/var/lib/fwupd"
            ];
            users.mario = mario;
          };
          preserveAt."/cache".users.mario.directories = cached;
        };
      };
  };
}
