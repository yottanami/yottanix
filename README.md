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
