{ config, pkgs, lib, inputs, ... }:

# A VM to try changes in before switching the laptops.
#
# Boot the VM with UEFI firmware: common.nix uses systemd-boot, which needs
# EFI.  In virt-manager pick Firmware "UEFI" (OVMF) under Overview before the
# first boot; with plain QEMU pass the OVMF firmware (-bios OVMF.fd, or the
# pflash pair).  BIOS firmware won't boot it.
#
# hardware-configuration.nix isn't in the repo: generate it inside the VM
# (`nixos-generate-config`), copy it here and `git add` it.  flake.nix only
# defines yottavm when that file exists.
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
}
