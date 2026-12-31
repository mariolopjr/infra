# Local inference: Splash serves http://localhost:8000/v1 under launchd. Models live in
# ~/.local/share/models, too big for the store: `fetch-models` downloads the pinned revisions.
{
  den.aspects.local-llm.provides.to-users.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.splash;
      models = "${config.xdg.dataHome}/models";
      # Community port for M1/M2 GPUs; upstream Splash needs M3.
      splash = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
        pname = "splash-m1";
        version = "1.9.3-m1";
        src = pkgs.fetchurl {
          url = "https://github.com/paperniuk/splash/releases/download/${finalAttrs.version}/splash-${finalAttrs.version}-arm64-macos26.tar.gz";
          hash = "sha256-TZlMhr7gfTxaskgVFa1srbktULtjwh9cTjQAxqaLVOQ=";
        };
        dontUpdateAutotoolsGnuConfigScripts = true;
        dontFixup = true; # any byte change breaks the code signature
        installPhase = ''
          mkdir -p $out/libexec $out/bin
          cp -R . $out/libexec/splash
          cat > $out/bin/splash <<SH
          #!/bin/sh
          export PYTHONDONTWRITEBYTECODE=1
          exec $out/libexec/splash/python/bin/python3 -u $out/libexec/splash/install/launcher.py "\$@"
          SH
          chmod +x $out/bin/splash
        '';
      });
      fetchModels = pkgs.writeShellApplication {
        name = "fetch-models";
        runtimeInputs = [ pkgs.python3Packages.huggingface-hub ];
        text = ''
          export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
        ''
        + lib.concatStrings (
          lib.mapAttrsToList (repo: m: ''
            hf download ${repo} ${lib.escapeShellArgs m.files} --revision ${m.rev} --local-dir "${models}/${repo}"
          '') cfg.models
        );
      };
    in
    {
      options.splash = {
        models = lib.mkOption {
          description = "Hugging Face repos to download.";
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                rev = lib.mkOption { type = lib.types.str; };
                files = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Files to download, all by default. GGUF repos hold every size of a model.";
                };
              };
            }
          );
        };
        model = lib.mkOption {
          type = lib.types.str;
          description = "The repo to serve. A repo with `files` serves the first one.";
        };
        draft = lib.mkOption {
          type = lib.types.str;
          description = "The repo of its DFlash2 draft model.";
        };
        settings = lib.mkOption {
          type = lib.types.attrsOf (lib.types.either lib.types.bool lib.types.str);
          description = "Options for `splash serve`.";
        };
      };

      config = {
        home.packages = [
          splash
          fetchModels
        ];

        splash.settings = {
          model = cfg.model;
          model-dir = lib.concatStringsSep "/" (
            [
              models
              cfg.model
            ]
            ++ lib.take 1 cfg.models.${cfg.model}.files
          );
          draft-model = "${models}/${cfg.draft}";
          offline = true;
          no-webui = true;
          persistent-cache = true;
          # Not a secret. A web page can't send the header from another origin, so it can't use the server.
          api-key = "local";
          port = "8000";
        };

        launchd.agents.splash = {
          enable = true;
          config = {
            ProgramArguments = [
              "${splash}/bin/splash"
              "serve"
            ]
            ++ lib.cli.toCommandLineGNU { } cfg.settings;
            RunAtLoad = true;
            KeepAlive = true;
            ThrottleInterval = 60; # until the models are downloaded, it exits at once
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/splash.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/splash.log";
          };
        };
      };
    };
}
