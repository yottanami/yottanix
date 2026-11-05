{ config, pkgs, lib, inputs, ... }:

let
  xautolockLocker = pkgs.writeShellScript "xautolock-locker" ''
    exec ${pkgs.lightdm}/bin/dm-tool lock
  '';

  xautolockCleanup = pkgs.writeShellScript "xautolock-cleanup" ''
    ${pkgs.procps}/bin/pkill xautolock || true
  '';

  audientMonitor = pkgs.writeShellApplication {
    name = "audient-monitor";
    runtimeInputs = with pkgs; [ pipewire gnugrep ];
    text = ''
      set -euo pipefail

      if [[ $# -ne 1 || ( "$1" != "on" && "$1" != "off" ) ]]; then
        echo "usage: audient-monitor on|off" >&2
        exit 1
      fi

      pw_link="${pkgs.pipewire}/bin/pw-link"

      # Input 2 is the front-panel combo input the synth is plugged into.
      # Under the current PipeWire UCM "HiFi" profile it is the raw device's
      # second capture channel. Match on the stable ":capture_AUX1" suffix so
      # a device-node rename (e.g. another profile change) does not silently
      # break this again. (The old names were "...pro-input-0:capture_AUX1".)
      capture_port="$("$pw_link" -o | grep -iE ':capture_AUX1$' | grep -i id14 | head -n1 || true)"

      # Line output = the studio monitors, left and right.
      mapfile -t playback_ports < <("$pw_link" -i | grep -iE 'id14.*line.*:playback_f[lr]$' || true)

      if [[ -z "$capture_port" ]]; then
        echo "audient-monitor: iD14 input 2 capture port not found (is the interface connected?)." >&2
        exit 1
      fi

      if [[ ''${#playback_ports[@]} -eq 0 ]]; then
        echo "audient-monitor: iD14 line-output ports not found." >&2
        exit 1
      fi

      pw_link_args=()
      if [[ "$1" == "off" ]]; then
        pw_link_args=(-d)
      fi

      # pw-link is idempotent enough for a toggle: linking an existing link or
      # unlinking a missing one just prints a notice and exits non-zero, so
      # swallow that instead of letting errexit abort the loop.
      for playback_port in "''${playback_ports[@]}"; do
        "$pw_link" "''${pw_link_args[@]}" "$capture_port" "$playback_port" || true
      done
    '';
  };

  bluezWithCodecs = pkgs.bluezFull or pkgs.bluez;

  # `claude` uses the default ~/.claude config (work account). It explicitly
  # clears CLAUDE_CONFIG_DIR so a shell that inherited the variable from a
  # pclaude session (tmux server, `!` commands, terminals spawned from it)
  # can't silently redirect it to the personal profile. `pclaude` points at a
  # separate config dir so it can be logged in with the personal account
  # independently.
  claudeWork = pkgs.writeShellScriptBin "claude" ''
    unset CLAUDE_CONFIG_DIR
    exec ${pkgs.claude-code}/bin/claude "$@"
  '';

  pclaude = pkgs.writeShellScriptBin "pclaude" ''
    export CLAUDE_CONFIG_DIR="$HOME/.pclaude"
    exec ${pkgs.claude-code}/bin/claude "$@"
  '';
in {
  imports = [
    inputs.noteditor.nixosModules.default
    inputs.sops-nix.nixosModules.sops
  ];

  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 5;
  };

  boot.loader.efi.canTouchEfiVariables = true;
  boot.supportedFilesystems = [ "ntfs" ];

  networking.hostId = "8425e349";
  networking.networkmanager.enable = true;
  # Allow dev servers to be reached from a phone on the LAN:
  #   8000  uvicorn backend
  #   5173  vite, which serves the murmuration pages in dev
  #   8443  murmuration's own server, which vite proxies sockets and audio to
  networking.firewall.allowedTCPPorts = [ 8000 5173 8443 ];

  services.tailscale = {
    enable = true;
    # Opens the WireGuard UDP port so direct connections work instead of
    # falling back to DERP relays.
    openFirewall = true;
  };
  # Accept anything arriving over the tailnet; access control lives in the
  # Tailscale ACLs instead of the local firewall.
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  time.timeZone = "Europe/Amsterdam";

  services.openssh.enable = true;

  # Start a single ssh-agent per login session with a fixed SSH_AUTH_SOCK that
  # is exported into every shell. Run `ssh-add` once after login and the key is
  # available in all terminals — no more `eval (ssh-agent -c)` per shell.
  programs.ssh.startAgent = true;

  # AddKeysToAgent makes ssh load the key into the agent automatically on first
  # use (e.g. first `git push`), so there's no need to run `ssh-add` manually —
  # just one passphrase prompt per login session.
  programs.ssh.extraConfig = ''
    Host *
      AddKeysToAgent yes
      IdentityFile ~/.ssh/yottanami
  '';

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  services.xserver.enable = true;
  # xfce4-power-manager (bundled with noteditor) talks to UPower over D-Bus
  # for battery/lid/brightness handling, so the daemon must be running.
  services.upower.enable = true;
  programs.noteditor.enable = true;
  programs.noteditor.package = inputs.noteditor.packages.x86_64-linux.default;
  programs.noteditor.dunstBrowser = "${pkgs.brave}/bin/brave --new-tab";

  # Default applications the noteditor WM launches via its app keybindings
  # (s-x terminal, s-b browser, s-m music).  The WM reads these env vars, so it
  # stays generic and the choice of program lives here in the host config.
  environment.sessionVariables = {
    TERMINAL = "alacritty";
    BROWSER = "brave";
    MUSIC_PLAYER = "spotify";
  };

  systemd.user.services.xautolock = {
    description = "Start xautolock with cleanup";
    after = [ "graphical-session.target" ];
    wantedBy = [ "default.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = xautolockCleanup;
      ExecStart = "${pkgs.xautolock}/bin/xautolock -time 10 -locker ${xautolockLocker}";
      Restart = "always";
    };
  };

  services.libinput.enable = true;
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    wireplumber.enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
    jack.enable = true;
  };

  users.groups.realtime = { };

  virtualisation.docker.enable = true;
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };

  services.printing.enable = true;

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  fonts = {
    enableDefaultPackages = true;
    packages = with pkgs; [
      vazirmatn
      open-dyslexic
      nerd-fonts.open-dyslexic
    ];
  };

  users.users.yottanami = {
    isNormalUser = true;
    shell = pkgs.fish;
    extraGroups = [ "wheel" "audio" "realtime" "networkmanager" "docker" "dialout" "video" ];
    packages = with pkgs; [
      vlc
      claudeWork
      audacity
      gimp
      alacritty
      brave
      gh
      jq
      k9s
      musescore
      prusa-slicer
      blender
      plexamp
      kubectl
      kicad-small
      teensy-udev-rules
      teensy-loader-cli
      libnotify
      tflint
      terraform
      terraform-ls
      spotify
    ];
  };

  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [
      "plexamp"
      "slack"
      "teensy-udev-rules"
      "teensyduino"
      "idea-ultimate"
      "unrar"
      "zoom"
      "cursor"
      "terraform"
      "postman"
      "via"
      "spotify"
    ];

  nixpkgs.config.allowUnfree = true;

  environment.systemPackages = with pkgs; [
    wget
    emacs
    pcmanfm
    spice-gtk
    unzip
    unrar
    zip
    socat
    ffmpeg
    nodejs
    docker-compose
    python3
    python3Packages.pip
    platformio
    libuv
    cifs-utils
    xautolock
    system-config-printer
    ruby-lsp
    # ruby-lsp compiles native gems (io-console, prism, ...) into its
    # composed bundle at startup, so a C toolchain must be on PATH.
    gcc
    gnumake
    # One gem environment so `rubocop` can load the plugins that project
    # .rubocop.yml files declare — separate rubyPackages.* entries in
    # systemPackages don't share a GEM_PATH, so rubocop never saw them.
    # rubocop-rails and rubocop-rake aren't in nixpkgs; build them from
    # rubygems.org, pinned to the versions gresb-reports locks.
    (ruby.withPackages (
      ps: with ps; [
        rubocop
        rubocop-performance
        activesupport # rubocop-rails runtime dep
        rack # rubocop-rails runtime dep
        (pkgs.buildRubyGem {
          inherit (pkgs) ruby;
          gemName = "rubocop-rails";
          version = "2.32.0";
          source.sha256 = "sha256-n8xiPIci/nHoNemcShi3QLWw0/tpkV1/B3fwB5SzBJA=";
        })
        (pkgs.buildRubyGem {
          inherit (pkgs) ruby;
          gemName = "rubocop-rake";
          version = "0.7.1";
          source.sha256 = "sha256-N5fytoEMPp33N2wm1fRPNHXtpZ6xrcOOb2Ls8CfLrk0=";
        })
      ]
    ))
    age
    htop
    nixd
    codex
    claudeWork
    pclaude
    ntfs3g
    mixid
    superfile
    # Backlight control for the noteditor WM's brightness keys.  The matching
    # udev rule below makes /sys/class/backlight writable by the `video' group.
    brightnessctl
    # `adb` for Flutter on-device dev. systemd (>=258) sets udev uaccess rules
    # automatically, so no `programs.adb`/`adbusers` group is needed anymore.
    android-tools
  ];

  programs.udevil.enable = true;
  programs.nix-ld.enable = true;
  programs.java.enable = true;

  # `nh os switch' rebuilds without needing the flake path or hostname.
  programs.nh = {
    enable = true;
    flake = "/home/yottanami/src/personal/yottanix";
  };

  # GVfs gives pcmanfm its virtual-filesystem backends (smb://, sftp://,
  # mtp://, trash:). spacefm mounted SMB via udevil instead, which is why
  # smb:// stopped working after the switch.
  services.gvfs.enable = true;

  programs.fish = {
    enable = true;
    shellAliases = {
      monitor-on = "${audientMonitor}/bin/audient-monitor on";
      monitor-off = "${audientMonitor}/bin/audient-monitor off";
    };
  };

  # `brightnessctl`'s rule grants the `video' group write access to the
  # backlight so brightness keys work without a setuid helper.
  services.udev.packages = [ pkgs.via pkgs.teensy-udev-rules pkgs.brightnessctl ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="2708", MODE="0660", GROUP="audio"
  '';

  nixpkgs.overlays = [
    (final: prev: {
      udevil = prev.udevil.overrideAttrs (_: {
        postInstall = ''
          sed -i 's/^allowed_types =.*/allowed_types = $KNOWN_FILESYSTEMS, file, cifs, nfs, curlftpfs, ftpfs, sshfs, davfs/' \
            $out/etc/udevil/udevil.conf
        '';
      });
    })

    (final: prev: {
      mixid = prev.stdenv.mkDerivation rec {
        pname = "mixid";
        version = "0.1.6";

        src = prev.fetchFromGitHub {
          owner = "TheOnlyJoey";
          repo = "MixiD";
          rev = version;
          hash = "sha256-IGiwnODVJ8TOrBVb+AkZGvY+yUgKCcAB/oMqsvRTD5A=";
        };

        imguiSrc = prev.fetchFromGitHub {
          owner = "ocornut";
          repo = "imgui";
          rev = "v1.92.4";
          hash = "sha256-DyQ2fh749S41UFdLto7TtxsnBsd7CBzAUFq36LeZZ5Y=";
        };

        nativeBuildInputs = with prev; [
          cmake
          pkg-config
        ];

        buildInputs = with prev; [
          glfw
          glew
          libusb1
          libGL
          libx11
          libxcursor
          libxi
          libxinerama
          libxrandr
          wayland
        ];

        cmakeFlags = [
          "-DLIBUSB_INCLUDE_DIR=${prev.libusb1.dev}/include/libusb-1.0"
          "-DLIBUSB_INCLUDE_DIRS=${prev.libusb1.dev}/include/libusb-1.0"
          "-DLIBUSB_LIBRARIES=${prev.libusb1}/lib/libusb-1.0.so"
        ];

        postPatch = ''
          substituteInPlace CMakeLists.txt \
            --replace-fail \
              'URL https://github.com/ocornut/imgui/archive/refs/tags/v1.92.4.tar.gz' \
              'SOURCE_DIR ${imguiSrc}'
        '';

        installPhase = ''
          runHook preInstall
          install -Dm755 MixiD $out/bin/MixiD
          ln -s $out/bin/MixiD $out/bin/mixid
          runHook postInstall
        '';

        meta = with prev.lib; {
          description = "Unofficial Linux control panel for Audient iD interfaces";
          homepage = "https://github.com/TheOnlyJoey/MixiD";
          license = licenses.mit;
          platforms = platforms.linux;
          mainProgram = "mixid";
        };
      };
    })
  ];

  services.logind.settings.Login = {
    HandleLidSwitch = "suspend-then-hibernate";
    HandleLidSwitchExternalPower = "suspend-then-hibernate";
    HandleLidSwitchDocked = "ignore";
    LidSwitchIgnoreInhibited = true;
  };

  services.hardware.bolt.enable = true;

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    package = bluezWithCodecs;
  };

  services.blueman.enable = true;

  services.pipewire.wireplumber.configPackages = [
    (pkgs.writeTextDir "share/wireplumber/bluetooth.lua.d/51-high-quality.lua" ''
      bluez_monitor.properties = {
        ["bluez5.enable-sbc-xq"] = true;
        ["bluez5.enable-msbc"] = true;
        ["bluez5.enable-hw-volume"] = true;
        ["bluez5.default.profile"] = "a2dp-sink";
        ["bluez5.codecs"] = {
          "ldac", "aptx", "aptx_hd", "aac", "sbc_xq", "sbc"
        };
      }
    '')
  ];

  hardware.enableAllFirmware = true;
  hardware.enableRedistributableFirmware = true;

  systemd.user.services.mpris-proxy = {
    description = "Mpris proxy";
    after = [ "network.target" "sound.target" ];
    wantedBy = [ "default.target" ];
    serviceConfig.ExecStart = "${pkgs.bluez}/bin/mpris-proxy";
  };

  system.autoUpgrade = {
    enable = true;
    flake = inputs.self.outPath;
    flags = [ "--update-input" "nixpkgs" "-L" ];
    dates = "02:00";
    randomizedDelaySec = "45min";
  };

  # sops = {
  #   defaultSopsFile = ./secrets/openrouter.yaml;
  #   age.keyFile = "/var/keys/host.agekey";
  #   secrets.OPENROUTER_API_KEY = { };
  # };
  # environment.sessionVariables.OPENROUTER_API_KEY =
  #   config.sops.secrets.OPENROUTER_API_KEY;

  system.stateVersion = "24.06";
}
