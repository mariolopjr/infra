# Desktop: Ryzen 7 9800X3D, RTX 5080, ASUS ROG STRIX B850-I, 2TB SN850X + 2TB SN770 NVMe.
# Steam Remote Play host: headless Steam game mode on the 5080 (steam.nix), the monitor on the
# iGPU shows only the password greeter.
{ den, ... }:
{
  den.hosts.x86_64-linux.winterfell = {
    disks.main = "/dev/disk/by-id/nvme-WD_BLACK_SN850X_2000GB_22302C801545";
    disks.data = "/dev/disk/by-id/nvme-WD_BLACK_SN770_2TB_244647801062";
    users.mario = { };
  };

  den.aspects.winterfell = {
    includes = [
      den.aspects.disks
      den.aspects.desktop
      den.aspects.gaming
      den.aspects.fans
      den.aspects.mario-keys
      den.aspects.rex
    ];

    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        boot.initrd.availableKernelModules = [
          "nvme"
          "xhci_pci"
          "xhci_pci_prom21" # chipset USB (ensures a keyboard at the LUKS prompt)
          "ahci"
          "usbhid"
          "usb_storage"
          "sd_mod"
          # ponytail: both candidate NIC drivers for initrd SSH, drop the unused one once `lspci -k` says
          "r8169"
          "igc"
        ];

        # Remote reboots: `ssh -p 2222 root@<ip>`, then `systemd-tty-ask-password-agent` unlocks
        # both disks (one prompt when they share a passphrase).
        boot.initrd.systemd.network = {
          enable = true;
          networks."10-wired" = {
            matchConfig.Type = "ether";
            networkConfig.DHCP = "yes";
          };
        };
        boot.initrd.network.ssh = {
          enable = true;
          port = 2222; # its own host key: keeps known_hosts apart from the real sshd
          # String, not a path: limine appends it as an initrd secret on /boot, outside the store
          hostKeys = [ "/persist/etc/secrets/initrd/ssh_host_ed25519_key" ];
          authorizedKeys = lib.filter (
            k:
            lib.elem (lib.last (lib.splitString " " k)) [
              "dragonstone"
              "rex@iPhone"
            ]
          ) config.users.users.mario.openssh.authorizedKeys.keys;
        };
        # A renamed key comment would otherwise drop it silently and lock out the unlock
        assertions = [
          {
            assertion = lib.length config.boot.initrd.network.ssh.authorizedKeys == 2;
            message = "winterfell initrd SSH must accept exactly the dragonstone and rex@iPhone keys";
          }
        ];
        # The bootloader installs before activation, so a new key reaches /boot on the next rebuild
        system.activationScripts.initrd-ssh-key = ''
          key=/persist/etc/secrets/initrd/ssh_host_ed25519_key
          [ -s $key ] || { install -d -m 700 ''${key%/*}; ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f $key; }
        '';

        boot.kernelPackages = pkgs.linuxPackages_zen;
        services.scx-loader = {
          enable = true;
          config.default_sched = "scx_lavd";
        };
        boot.kernelModules = [
          "kvm-amd"
          "nct6775" # NCT6799D: 4 fan headers, 4 PWM
          "asus_ec_sensors" # VRM, chipset, water temps
        ];
        # PPD's state file is on the tmpfs root so set it as `performance` manually
        systemd.services.ppd-performance = {
          # PPD orders itself after multi-user.target
          wantedBy = [ "power-profiles-daemon.service" ];
          after = [ "power-profiles-daemon.service" ];
          bindsTo = [ "power-profiles-daemon.service" ];
          serviceConfig.Type = "oneshot";
          script = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set performance";
        };
        # Disable 5080 FE RGB
        systemd.services.gpu-rgb-off =
          let
            sleep = [
              "suspend.target"
              "hibernate.target"
              "hybrid-sleep.target"
              "suspend-then-hibernate.target"
            ];
          in
          {
            wantedBy = [ "multi-user.target" ] ++ sleep;
            after = [ "systemd-modules-load.service" ] ++ sleep;
            # No HID/USB/i2c access
            serviceConfig = {
              Type = "oneshot";
              DynamicUser = true;
              RuntimeDirectory = "gpu-rgb-off";
            };
            environment.HOME = "/run/gpu-rgb-off"; # OpenRGB writes its config here
            script = ''${lib.getExe pkgs.openrgb} --noautoconnect -d "RTX 5080" -m off'';
          };
        environment.systemPackages = [ pkgs.just ]; # `rebuild`, without the dev aspect
        # Magic packet wakes any wired NIC; WoL must also be on in the firmware
        networking.networkmanager.settings.connection."ethernet.wake-on-lan" = 64;
        # nvidia-offload's variables: gamescope and every game it launches render on the 5080
        systemd.user.services.steam-headless.environment = {
          __NV_PRIME_RENDER_OFFLOAD = "1";
          __NV_PRIME_RENDER_OFFLOAD_PROVIDER = "NVIDIA-G0";
          __GLX_VENDOR_LIBRARY_NAME = "nvidia";
          __VK_LAYER_NV_optimus = "NVIDIA_only";
        };
        # Always reachable for streaming: never sleeps (power-off + Wake-on-LAN still works)
        systemd.sleep.settings.Sleep = {
          AllowSuspend = "no";
          AllowHibernation = "no";
          AllowHybridSleep = "no";
          AllowSuspendThenHibernate = "no";
        };
        # comma and its nix-index database: not needed on a streaming box
        programs.nix-index-database.comma.enable = lib.mkForce false;
        programs.nix-index.enable = false;
        services.smartd.enable = true;
        hardware.enableRedistributableFirmware = true;
        hardware.cpu.amd.updateMicrocode = true;

        services.xserver.videoDrivers = [ "nvidia" ];
        hardware.graphics.enable32Bit = true;
        hardware.nvidia = {
          open = true;
          modesetting.enable = true;
          powerManagement.enable = true;
          nvidiaPersistenced = true; # no display on the 5080: keep it initialized between streams
          package = config.boot.kernelPackages.nvidiaPackages.stable;
          prime = {
            offload.enable = true;
            offload.enableOffloadCmd = true;
            amdgpuBusId = "PCI:13:0:0";
            nvidiaBusId = "PCI:1:0:0";
          };
        };
      };
  };
}
