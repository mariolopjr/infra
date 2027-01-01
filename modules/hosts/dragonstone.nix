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
      den.aspects.local-llm
      den.aspects.pi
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
        # Lighter spare, 13 GB instead of 17.5 but weak at Rust: Jundot/Qwen4-35B-A3B-oQ3h-mtp with
        # incoai/Qwen4-35B-A3B-DFlash2, see modules/features/local-llm/coding-runs.jsonl
        home-manager.users.mario.splash = {
          model = "ISTA-DASLab/NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-GGUF";
          draft = "tlwu/NemoChonk-Nano-95B-A7B-DFlash2";
          models = {
            "ISTA-DASLab/NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-GGUF" = {
              rev = "e91443894077fb5c48c426c242fe05e277bf9137";
              files = [ "NemoChonk-Nano-95B-A7B-Preview-GSQ-RCO-IQ3_XXS.gguf" ];
            };
            "tlwu/NemoChonk-Nano-95B-A7B-DFlash2".rev = "9ab9d4aa5aa89e631f4f2e8b640e96e03943abd6";
          };
          settings = {
            served-model-name = "mistral-nano";
            max-memory = "18G"; # holds a third of the experts, the rest streams from SSD
            max-cache-disk = "20G";
            idle-release = "30m"; # give the RAM back to Xcode
            thinking-token-budget = "4000"; # keeps a reply from being all thinking
            language-only = true;
            activations = "bf16";
          };
        };
        home-manager.users.mario.pi = {
          settings = {
            defaultProvider = "splash";
            defaultModel = "mistral-nano";
            defaultThinkingLevel = "low";
            enabledModels = lib.mkBefore [ "splash/mistral-nano" ]; # the first one is what pi starts with
          };
          agents.mistral = {
            model = "splash/mistral-nano:low";
            description = "Runs on this Mac and costs nothing, one at a time. Small tasks with few files, the design fully written down and a test that shows when it is right";
          };
          models.providers.splash = {
            baseUrl = "http://localhost:8000/v1";
            api = "openai-completions";
            apiKey = "local";
            models = [
              {
                id = "mistral-nano";
                contextWindow = 80000; # Splash fits 81,905 in this memory
                maxTokens = 16384;
                reasoning = true;
                # Always thinks: low, high or max. pi's own formats don't pass these to Splash
                compat = {
                  thinkingFormat = "chat-template";
                  chatTemplateKwargs.reasoning_effort."$var" = "thinking.effort";
                };
                thinkingLevelMap = {
                  off = null;
                  minimal = null;
                  low = "low";
                  medium = null;
                  high = "high";
                  xhigh = null;
                  max = "max";
                };
              }
            ];
          };
        };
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
