{ config, pkgs, lib, inputs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../common.nix
  ];

  networking.hostName = "yottavm";

  # Lets the host shut down, reboot and freeze the guest cleanly
  # (virsh shutdown, snapshots) instead of pulling the plug.
  services.qemuGuest.enable = true;
  # SPICE agent: shared clipboard and resizing the display with the window,
  # in UTM and virt-manager.
  services.spice-vdagentd.enable = true;

  # No nightly upgrade in the VM: most nights it would build packages from
  # source (aarch64), and it's for trying changes by hand anyway.
  system.autoUpgrade.enable = false;

  # Personal-only packages (merged with common.nix's user package list).
  users.users.yottanami.packages = with pkgs; [
    obs-cmd # macropad: drive OBS (scene switch, record toggle) over obs-websocket
  ];

  # HiDPI: panel is ~323 DPI (3840x2400 on ~14"). Set X DPI so the greeter and
  # all X11/EXWM sessions scale to a readable size instead of native 96 DPI.
  services.xserver.dpi = 192; # exact 2x of 96

  # HiDPI: larger console (TTY) font and X cursor so they aren't tiny.
  console.font = "${pkgs.terminus_font}/share/consolefonts/ter-132n.psf.gz";
  environment.variables.XCURSOR_SIZE = "48";

  # Desktop session is noteditor (EXWM), enabled in common.nix — no GNOME here.
  services.xserver.displayManager.sessionCommands = ''
	${pkgs.spice-vdagent}/bin/spice-vdagent
'';

  services.xserver.xkb.layout = "usnum,ir";
  services.xserver.xkb.options = "grp:alt_caps_toggle,lv3:ralt_switch";
  # Custom "us" with numbers on the QWERTY row via Right Alt (broken number row).
  # Right Alt + Q W E R T Y U I O P        -> 1 2 3 4 5 6 7 8 9 0
  # Right Alt + Shift + Q W E R T Y U I O P -> ! @ # $ % ^ & * ( )
  services.xserver.xkb.extraLayouts.usnum = {
    description = "US with number layer on QWERTY (Right Alt)";
    languages = [ "eng" ];
    symbolsFile = ../../xkb/usnum.xkb;
  };

  # The Elgato Prompter is a DisplayLink USB display (vendor 17e9), not a plain
  # HDMI/DP monitor: it only lights up once the proprietary DisplayLink driver +
  # evdi module feed it a video stream.  Listing "displaylink" pulls in the
  # driver, the evdi kernel module, and the dlm.service.  "modesetting" stays
  # first so the Intel GPU keeps driving the internal panel.  The driver
  # downloads itself (the overlay in common.nix, ideas#1186).
  services.xserver.videoDrivers = [ "modesetting" "displaylink" ];

  programs.obs-studio = {
    enable = true;
    enableVirtualCamera = true;
    plugins = with pkgs.obs-studio-plugins; [
      droidcam-obs
    ];
  };
}
