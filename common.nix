{ config, pkgs, lib, inputs, ... }:

let
  # Packages that build for this machine. The aarch64 VM (UTM on the M1 Mac,
  # ideas#1189) can't have the x86_64-only ones (spotify, plexamp, via, ...);
  # on the laptops this keeps every package, so the lists below stay whole
  # and new entries are covered too.
  onHost = lib.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform);
  # noteditor's media player: spotify where it builds, mpv elsewhere.
  spotifyOnHost = lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.spotify;

  xautolockLocker = pkgs.writeShellScript "xautolock-locker" ''
    exec ${pkgs.lightdm}/bin/dm-tool lock
  '';

  xautolockCleanup = pkgs.writeShellScript "xautolock-cleanup" ''
    ${pkgs.procps}/bin/pkill xautolock || true
  '';

  # Hardware monitoring for the Audient iD14 (MkII, USB 2708:0008).
  #
  # The iD14 has an on-board DSP mixer; raising an input's fader in its "Main
  # Mix" sends that input straight to the monitor / line outputs with zero
  # latency. There is no official Linux tool, so this reproduces the single USB
  # control transfer MixiD's set_channel_volume() issues: bmRequestType 0x21,
  # bRequest SET_CUR (0x1), wValue 0x0100 + chan*6 {,+1}, wIndex 0x3c00 | the
  # spare vendor/DFU interface. Verified on this MkII: the firmware accepts the
  # request on that spare interface, so snd-usb-audio keeps the audio
  # interfaces and playback keeps running. chan is 0-indexed, input 2 == 1.
  # (MixiD itself is GUI-only; mixid is still installed for interactive use.)
  audientIdmonSrc = pkgs.writeText "audient-idmon.c" ''
    #include <libusb.h>
    #include <stdint.h>
    #include <stdio.h>
    #include <stdlib.h>

    static uint16_t float_to_u16(float v) { return (uint16_t)(-32768 + 32767 * v); }

    int main(int argc, char **argv) {
      if (argc < 2) { fprintf(stderr, "usage: audient-idmon <level 0..1> [chan]\n"); return 2; }
      float level = (float)atof(argv[1]);
      int chan = (argc >= 3) ? atoi(argv[2]) : 1;   /* input 2 == chan 1 */
      if (level < 0) level = 0;
      if (level > 1) level = 1;

      libusb_context *ctx = NULL;
      if (libusb_init(&ctx) != 0) { fprintf(stderr, "libusb_init failed\n"); return 1; }

      libusb_device_handle *h = libusb_open_device_with_vid_pid(ctx, 0x2708, 0x0008);
      if (!h) { fprintf(stderr, "iD14 MkII (2708:0008) not found / not accessible\n"); return 1; }

      int iface = -1;
      struct libusb_config_descriptor *cfg;
      if (libusb_get_active_config_descriptor(libusb_get_device(h), &cfg) == 0) {
        for (int i = 0; i < cfg->bNumInterfaces; i++) {
          const struct libusb_interface_descriptor *a = &cfg->interface[i].altsetting[0];
          if (a->bInterfaceClass == LIBUSB_CLASS_APPLICATION ||
              a->bInterfaceClass == LIBUSB_CLASS_VENDOR_SPEC) { iface = a->bInterfaceNumber; break; }
        }
        libusb_free_config_descriptor(cfg);
      }
      if (iface < 0) { iface = 0; libusb_set_auto_detach_kernel_driver(h, 1); }

      if (libusb_claim_interface(h, iface) != 0) {
        fprintf(stderr, "claim interface %d failed\n", iface);
        libusb_close(h); libusb_exit(ctx); return 1;
      }

      uint16_t vol = float_to_u16(level);
      int r1 = libusb_control_transfer(h, 0x21, 0x1, 0x0100 + (chan * 6),     0x3c00 | iface, (unsigned char *)&vol, 2, 1000);
      int r2 = libusb_control_transfer(h, 0x21, 0x1, 0x0100 + (chan * 6) + 1, 0x3c00 | iface, (unsigned char *)&vol, 2, 1000);

      libusb_release_interface(h, iface);
      libusb_close(h); libusb_exit(ctx);
      if (r1 < 0 || r2 < 0) {
        fprintf(stderr, "control transfer failed: %s\n", libusb_error_name(r1 < 0 ? r1 : r2));
        return 1;
      }
      return 0;
    }
  '';

  audientIdmon = pkgs.runCommandCC "audient-idmon" {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.libusb1 ];
  } ''
    mkdir -p "$out/bin"
    $CC -O2 -o "$out/bin/audient-idmon" ${audientIdmonSrc} $(pkg-config --cflags --libs libusb-1.0)
  '';

  audientMonitor = pkgs.writeShellApplication {
    name = "audient-monitor";
    runtimeInputs = [ audientIdmon ];
    text = ''
      set -euo pipefail

      if [[ $# -lt 1 || $# -gt 2 || ( "$1" != "on" && "$1" != "off" ) ]]; then
        echo "usage: audient-monitor on|off [level 0..1]" >&2
        exit 1
      fi

      # Inputs 1 and 2 are channel indices 0 and 1 in the iD14 Main Mix.
      # Raise both so a mic or synth on either front-panel combo input is
      # monitored at zero latency. The old pw-link loopback fed every capture
      # input to the line out; narrowing the hardware mix to input 2 alone
      # left anything on input 1 audible only through OBS's software monitor,
      # whose resampling made it sound wrong. "on" defaults to 0.80 (the level
      # we settled on); "off" drops both to 0.
      level=0
      if [[ "$1" == "on" ]]; then
        level="''${2:-0.80}"
      fi

      audient-idmon "$level" 0
      audient-idmon "$level" 1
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
    inputs.home-manager.nixosModules.home-manager
  ];

  # Home-manager manages yottanami's user dotfiles (see home.nix).
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.backupFileExtension = "hmbak"; # back up pre-existing ~/.ssh/config etc.
  home-manager.extraSpecialArgs = { inherit inputs; };
  home-manager.users.yottanami = import ./home.nix;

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
  # DisplayLink (the Elgato Prompter) is turned on per host, in
  # hosts/yottaPersonal and hosts/yottaWork; its driver comes from the overlay
  # below (ideas#1186).
  # xfce4-power-manager (bundled with noteditor) talks to UPower over D-Bus
  # for battery/lid/brightness handling, so the daemon must be running.
  services.upower.enable = true;
  # The EXWM session has no XFCE session manager, so nothing sets up xfconf.
  # xfce4-power-manager reads its settings (lid action, logind-handle-lid-switch)
  # from xfconfd over D-Bus; without it it falls back to compiled defaults, keeps
  # a "handle-lid-switch" inhibitor and does nothing on lid close, so the logind
  # HandleLidSwitch policy below never runs.
  #
  # xfconf ships its D-Bus service file with `SystemdService=xfconfd.service`, so
  # the dbus-broker we use will ONLY activate it through that systemd *user* unit.
  # Registering just the service file (services.dbus.packages = [ pkgs.xfconf ])
  # is not enough: the unit itself is missing and activation fails with
  # "Activation request for 'org.xfce.Xfconf' failed: The systemd unit
  # 'xfconfd.service' could not be found", so xfconfd never starts.
  # programs.xfconf.enable installs BOTH the D-Bus service file and the systemd
  # user unit (services.dbus.packages + systemd.packages), so xfconfd is actually
  # activatable and the logind-handle-lid-switch=true that noteditor sets sticks.
  programs.xfconf.enable = true;
  programs.noteditor.enable = true;
  programs.noteditor.apps = {
    browser = "brave";
    terminal = "alacritty";
    mediaPlayer = if spotifyOnHost then "spotify" else "mpv";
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

  # slock verifies the password by reading the shadow hash directly, so it must
  # run setuid root.  programs.slock.enable installs it and generates the setuid
  # wrapper at ${config.security.wrapperDir}/slock.  This deliberately does NOT
  # go through PAM: i3lock had a working PAM service ("i3lock") and still
  # rejected every (correct) password, leaving the screen permanently locked, so
  # we sidestep PAM entirely.
  programs.slock.enable = true;

  # Lock the screen before the machine sleeps.  xss-lock listens for logind's
  # "lock session" and PrepareForSleep signals, takes a delay inhibitor and
  # runs the locker before the suspend goes through, so on resume the lock
  # screen is already up.  This is the suspend/lid-close locker; xautolock above
  # still covers idle.  Without it nothing locks on suspend, and
  # xfce4-power-manager's own lock-on-suspend only prints "none of the screen
  # lock tools ran successfully" because its built-in locker list knows nothing
  # about slock.
  #
  # Two deliberate choices:
  #   * Call the setuid wrapper, not ${pkgs.slock}/bin/slock, or slock cannot
  #     read the shadow file and no password unlocks it (the i3lock symptom).
  #   * No --transfer-sleep-lock: slock does not understand XSS_SLEEP_LOCK_FD and
  #     would hold the sleep inhibitor open for its whole lifetime, blocking
  #     suspend until you unlocked.  slock maps its window within milliseconds,
  #     well before the suspend transition finishes, so the screen is still
  #     covered on resume.
  systemd.user.services.xss-lock = {
    description = "Lock the screen with slock before the system sleeps";
    after = [ "graphical-session.target" ];
    wantedBy = [ "default.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.xss-lock}/bin/xss-lock -- ${config.security.wrapperDir}/slock";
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
    packages = onHost (with pkgs; [
      vlc
      claudeWork
      audacity
      gimp
      alacritty
      brave
      gh
      git
      jq
      k9s
      musescore
      prusa-slicer
      blender
      kubectl
      kicad-small
      teensy-udev-rules
      teensy-loader-cli
      libnotify
      tflint
      terraform
      terraform-ls
      spotify
    ]) ++ lib.optional (!spotifyOnHost) pkgs.mpv;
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

  environment.systemPackages = onHost (with pkgs; [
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
    xss-lock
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
    # Remote desktop client (open-source TeamViewer/AnyDesk alternative).
    rustdesk
  ]);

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
  services.udev.packages = onHost [ pkgs.via pkgs.teensy-udev-rules pkgs.brightnessctl ];

  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="2708", MODE="0660", GROUP="audio"
    # M-Flasher: JieLi download mode (USB disk "WL8x UBOOT1.00", 4C4A:8057).
    # `uaccess` gives the logged-in user an ACL on the SCSI-generic node so
    # M-Flasher reaches the unit without root or the `disk' group. The second
    # rule is for a build with the `usb' feature (libusb). See
    # ~/src/personal/m-flasher/linux/70-m-flasher.rules.
    SUBSYSTEM=="scsi_generic", ATTRS{idVendor}=="4c4a", ATTRS{idProduct}=="8057", TAG+="uaccess"
    SUBSYSTEM=="usb", ATTR{idVendor}=="4c4a", ATTR{idProduct}=="8057", TAG+="uaccess"
  '';

  nixpkgs.overlays = [
    # pkgs.noteditor, which programs.noteditor's package defaults to.
    inputs.noteditor.overlays.default

    # The DisplayLink driver, downloaded instead of added to the store by hand
    # (ideas#1186). nixpkgs uses requireFile because of the click-through
    # EULA; using this overlay means the owner accepts the DisplayLink licence
    # for their own machines. The zip is never in this repo, which is public,
    # and the licence doesn't allow redistributing it. Same name and hash as
    # nixpkgs' requireFile, so it's the same store path. Only hosts that list
    # displaylink in services.xserver.videoDrivers build it.
    # If the download breaks, the build fails loudly: a 404, or a hash
    # mismatch if Synaptics replaces the file. Then take the new link from
    # Synaptics' Ubuntu driver page
    # (https://www.synaptics.com/products/displaylink-usb-graphics-software-ubuntu-62)
    # and update url and hash; if nixpkgs moves to a new driver version, also
    # the name, which must be the one its requireFile asks for.
    (final: prev: {
      displaylink = prev.displaylink.overrideAttrs (_: {
        src = prev.fetchurl {
          name = "displaylink-620.zip";
          url = "https://www.synaptics.com/sites/default/files/exe_files/2025-09/DisplayLink%20USB%20Graphics%20Software%20for%20Ubuntu6.2-EXE.zip";
          hash = "sha256-JQO7eEz4pdoPkhcn9tIuy5R4KyfsCniuw6eXw/rLaYE=";
        };
      });
    })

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

    # Audient iD14: keep the interface open instead of idle-suspending it.
    # Under USB passthrough the suspend/resume cycle produced resync glitches
    # and the device occasionally dropping off the bus. Harmless on bare metal.
    (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/51-audient-id14.conf" ''
      monitor.alsa.rules = [
        {
          matches = [
            { node.name = "~alsa_.*[iI]D14.*" }
          ]
          actions = {
            update-props = {
              session.suspend-timeout-seconds   = 0
              node.pause-on-idle                = false
            }
          }
        }
      ]
    '')
  ];

  # Audient iD14: present the two mono mic/line inputs as ONE stereo source
  # ("Audient Stereo In", ch1 = Left, ch2 = Right) instead of two independent
  # mono nodes. OBS was capturing the two split mono sources as separate streams
  # that drifted apart and produced ~150ms periodic audio dropouts in recordings.
  # Point OBS's audio input at "AudientStereoIn". module-combine-stream matches
  # the device dynamically, so it also works after plugging the interface in.
  services.pipewire.extraConfig.pipewire."51-audient-stereo-in" = {
    "context.modules" = [
      {
        name = "libpipewire-module-combine-stream";
        args = {
          "combine.mode" = "source";
          "node.name" = "AudientStereoIn";
          "node.description" = "Audient Stereo In";
          "combine.latency-compensate" = false;
          "combine.props" = {
            "audio.position" = [ "FL" "FR" ];
          };
          "stream.props" = { };
          "stream.rules" = [
            {
              matches = [
                { "node.name" = "alsa_input.usb-Audient_Audient_iD14-00.HiFi__Mic1__source"; }
              ];
              actions.create-stream = {
                "audio.position" = [ "MONO" ];
                "combine.audio.position" = [ "FL" ];
              };
            }
            {
              matches = [
                { "node.name" = "alsa_input.usb-Audient_Audient_iD14-00.HiFi__Mic2__source"; }
              ];
              actions.create-stream = {
                "audio.position" = [ "MONO" ];
                "combine.audio.position" = [ "FR" ];
              };
            }
          ];
        };
      }
    ];
  };

  hardware.enableAllFirmware = true;
  hardware.enableRedistributableFirmware = true;

  systemd.user.services.mpris-proxy = {
    description = "Mpris proxy";
    after = [ "network.target" "sound.target" ];
    wantedBy = [ "default.target" ];
    serviceConfig.ExecStart = "${pkgs.bluez}/bin/mpris-proxy";
  };

  # Every night each host switches to what's on main, with main's flake.lock:
  # nixpkgs moves only when a merged PR bumps the lock (ideas#1190). The repo
  # is public, so the fetch needs no credentials. nixos-rebuild picks the
  # host by its hostname, which matches its nixosConfigurations name.
  system.autoUpgrade = {
    enable = lib.mkDefault true;
    flake = "github:yottanami/yottanix";
    flags = [ "-L" ];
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
