# macOS preferences
let
  hk = enabled: parameters: {
    inherit enabled;
    value = {
      type = "standard";
      inherit parameters;
    };
  };
in
{
  den.aspects.workstation.darwin =
    { config, ... }:
    let
      home = "/Users/${config.system.primaryUser}";
    in
    {
      networking.computerName = config.networking.hostName;
      security.pam.services.sudo_local.touchIdAuth = true;
      system.defaults = {
        ".GlobalPreferences"."com.apple.mouse.scaling" = 3.0;
        NSGlobalDomain = {
          AppleInterfaceStyle = "Dark";
          ApplePressAndHoldEnabled = false;
          AppleShowAllExtensions = true;
          "com.apple.keyboard.fnState" = true;
          "com.apple.trackpad.scaling" = 2.5;
          NSAutomaticCapitalizationEnabled = false;
          NSAutomaticDashSubstitutionEnabled = false;
          NSAutomaticPeriodSubstitutionEnabled = false;
          NSAutomaticQuoteSubstitutionEnabled = false;
          NSAutomaticSpellingCorrectionEnabled = false;
        };
        trackpad.Clicking = true;
        # macOS tiling is disabled since Rectangle Pro handles tiling
        WindowManager = {
          EnableTiledWindowMargins = false;
          EnableTilingByEdgeDrag = false;
          EnableTilingOptionAccelerator = false;
          EnableTopTilingByEdgeDrag = false;
        };
        finder = {
          FXDefaultSearchScope = "SCcf";
          FXPreferredViewStyle = "clmv";
          NewWindowTarget = "Home";
          ShowPathbar = true;
          ShowStatusBar = true;
        };
        iCal = {
          CalendarSidebarShown = true;
          "TimeZone support enabled" = true;
        };
        SoftwareUpdate.AutomaticallyInstallMacOSUpdates = true;
        loginwindow.GuestEnabled = false;
        dock = {
          autohide = true;
          autohide-delay = 0.0;
          autohide-time-modifier = 0.25;
          largesize = 72;
          magnification = true;
          minimize-to-application = true;
          mru-spaces = false;
          orientation = "right";
          show-process-indicators = true;
          show-recents = false;
          showhidden = true;
          tilesize = 52;
          persistent-apps = [
            "/Applications/Safari.app"
            "/System/Applications/Messages.app"
            "/System/Applications/Mail.app"
            "${home}/Applications/Home Manager Apps/Rex.app"
            "/System/Applications/Photos.app"
            "/System/Applications/Music.app"
            "/Applications/Steam.app"
          ];
          persistent-others = [
            {
              folder = {
                path = "${home}/Downloads";
                arrangement = "date-modified";
                displayas = "folder";
                showas = "grid";
              };
            }
          ];
        };
        # Written as one dict, so every entry must be listed or it reverts to its macOS default.
        # Symbolic hotkeys apply after logout/login.
        CustomUserPreferences."com.apple.symbolichotkeys".AppleSymbolicHotKeys = {
          # accessibility (zoom, contrast, VoiceOver) shortcuts: off
          "15".enabled = false;
          "16".enabled = false;
          "17".enabled = false;
          "18".enabled = false;
          "19".enabled = false;
          "20".enabled = false;
          "21".enabled = false;
          "22".enabled = false;
          "23".enabled = false;
          "24".enabled = false;
          "25".enabled = false;
          "26".enabled = false;
          # Cmd+Space is assigned to Alfred, Spotlight is configured to use Shift+Cmd+Space
          "60" = hk false [
            32
            49
            262144
          ];
          "61" = hk false [
            32
            49
            786432
          ];
          "64" = hk true [
            32
            49
            1179648
          ];
          # move a space left/right
          "79" = hk true [
            65535
            123
            8650752
          ];
          "80" = hk true [
            65535
            123
            8781824
          ];
          "81" = hk true [
            65535
            124
            8650752
          ];
          "82" = hk true [
            65535
            124
            8781824
          ];
          # Ctrl+1..0: switch to desktop 1..10
          "118" = hk true [
            65535
            18
            262144
          ];
          "119" = hk true [
            65535
            19
            262144
          ];
          "120" = hk true [
            65535
            20
            262144
          ];
          "121" = hk true [
            65535
            21
            262144
          ];
          "122" = hk true [
            65535
            23
            262144
          ];
          "123" = hk true [
            65535
            22
            262144
          ];
          "124" = hk true [
            65535
            26
            262144
          ];
          "125" = hk true [
            65535
            28
            262144
          ];
          "126" = hk true [
            65535
            25
            262144
          ];
          "127" = hk true [
            65535
            29
            262144
          ];
          "128" = hk false [
            65535
            18
            786432
          ];
          "164" = hk false [
            65535
            65535
            0
          ];
        };
      };
    };
}
