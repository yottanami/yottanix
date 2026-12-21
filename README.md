# yottanix

My NixOS configuration, as a flake, for three hosts: `yottapersonal`,
`yottawork` and `yottavm` (a VM for trying changes before switching the
laptops). Settings shared by all of them live in `common.nix`; each host's
own are in `hosts/<Host>/default.nix`.

Run the commands below from the repo root.

## Switch a host

```sh
sudo nixos-rebuild switch --flake .#yottapersonal
sudo nixos-rebuild switch --flake .#yottawork
sudo nixos-rebuild switch --flake .#yottavm
```

## Check before switching

```sh
nix flake check
nixos-rebuild dry-build --flake .#yottapersonal
```

`dry-build` evaluates the host and lists what would be built or downloaded,
without changing the system. Use the host you're about to switch.

## Update the inputs

All of them (nixpkgs, sops-nix, noteditor):

```sh
nix flake update
```

Just noteditor:

```sh
nix flake update noteditor
```

Both rewrite `flake.lock`; commit it with the change.

## How the laptops get updates

`yottapersonal` and `yottawork` upgrade themselves every night at 02:00 (up to
45 minutes later). They switch to whatever is on `main` of
`github:yottanami/yottanix`, with `main`'s `flake.lock`, so a host runs exactly
what's merged. Nothing updates the inputs on its own: nixpkgs (or noteditor)
moves when a PR that bumps `flake.lock` is merged, and the hosts pick it up at
the next 02:00 run. Changes that are only on a local checkout or a branch
don't reach them until they're on `main`.

To run the same upgrade now instead of waiting:

```sh
sudo systemctl start nixos-upgrade.service
journalctl -u nixos-upgrade.service -f
```

`yottavm` has the nightly upgrade turned off; switch it by hand.

## Build with the local noteditor checkout

The `noteditor` input follows GitHub. To try uncommitted noteditor changes,
point it at the local checkout for one build, without touching `flake.lock`:

```sh
sudo nixos-rebuild switch --flake .#yottapersonal --override-input noteditor path:/home/yottanami/src/personal/noteditor
```

## DisplayLink on the laptops

`yottapersonal` and `yottawork` turn on the DisplayLink driver (for the
Elgato Prompter); `yottavm` doesn't. The driver downloads itself from
Synaptics during the build, through an overlay in `common.nix`, so nothing
needs adding to the store by hand. Using it means accepting the DisplayLink
licence. If Synaptics moves or replaces the file, the build stops with a 404
or a hash mismatch; the comment next to the overlay says what to update.

## Set up the VM host

`yottavm` only exists once the VM's own `hardware-configuration.nix` is in
the repo, so it's added from inside the VM.

1. Create the VM with UEFI firmware: `common.nix` uses systemd-boot, which
   won't boot under BIOS. In virt-manager, set Firmware to "UEFI" (OVMF)
   under Overview before the first boot.
2. Install NixOS in it from the installer as usual, then generate its
   hardware configuration:
   ```sh
   sudo nixos-generate-config
   ```
3. Copy it into this repo, in the VM, and track it (a flake only sees files
   git tracks):
   ```sh
   cp /etc/nixos/hardware-configuration.nix hosts/yottaVM/
   git add hosts/yottaVM/hardware-configuration.nix
   ```
   Leave it staged, but don't commit it: the generated file stays out of
   the repo. A plain `git commit` in this checkout would include it, so
   commit other changes here with their paths (`git commit flake.lock`).
4. Switch:
   ```sh
   sudo nixos-rebuild switch --flake .#yottavm
   ```

## NixOS in UTM on an Apple Silicon Mac

`yottavm` also runs as an aarch64 guest in UTM on an M1 or later Mac. The
steps are the ones above, with these differences:

1. In UTM, create the VM with Virtualize, Linux, and the QEMU backend (not
   Apple Virtualization). UTM's aarch64 VMs boot UEFI by default, which is
   what systemd-boot needs, so leave the firmware as it is. Boot the aarch64
   NixOS installer ISO.
2. After installing, generate `hardware-configuration.nix` in the guest and
   track it as in step 3 above. It sets
   `nixpkgs.hostPlatform = "aarch64-linux"`, which is what makes `yottavm`
   build for ARM.
3. A fresh install doesn't have git or flakes enabled yet (yottanix turns
   flakes on), so the first clone and switch look like this:
   ```sh
   nix-shell -p git
   git clone https://github.com/yottanami/yottanix && cd yottanix
   # step 3 above: copy and `git add` hardware-configuration.nix
   sudo env NIX_CONFIG='experimental-features = nix-command flakes' \
     nixos-rebuild switch --flake .#yottavm
   ```
   After that, `sudo nixos-rebuild switch --flake .#yottavm` as usual.

Some apps only build for x86_64, so the ARM guest goes without them: plexamp,
spotify and via (its udev rules). `common.nix` filters the package lists by
platform rather than removing anything, so the laptops still get all of them.
noteditor's media player is mpv there instead of spotify. The guest also
runs the SPICE agent, for the shared clipboard and resizing the display with
the window.

<!-- ruleset test, ideas#1198: reverted right after -->
