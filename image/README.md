# Fast-boot image

A minimal HiFiBerry OS image based on Raspberry Pi OS (trixie, 64 bit), for
HiFiBerry sound cards. aas is the only audio server; PipeWire is not installed.

On a Raspberry Pi 4, measured from the start of the kernel: sound is ready after
about 6 s, the player API after 6.5 s, the web interface after 8 s. Other models
have not been measured yet.

## Build

    image/build

Needs Docker and about 5 GB of disk space, and takes a few minutes. The image is
checked at the end and written to `image/out/hifiberryos-fast.img`.

- Packages come from the HiFiBerry repository. A `.deb` in `image/debs/` is used
  instead of the published one, to try it out. Neither that folder nor
  `image/out/` is in git.

For test images only, as both allow sudo without a password:

    image/build key.pub                          # log in as hifiberry with a key
    image/build --ssh-ca ca.pub user@destination # log in as user with a certificate

## How it starts

1. The kernel starts systemd directly, without an initramfs. Only HiFiBerry's
   settings are in `config.txt`.
2. `config-boot` (hifiberry-configurator) finds the sound card, sets the volume
   and reads it back.
3. aas starts only if that succeeded, so it can never start at full volume. The
   reason for "no sound" is in `/run/hifiberry/config-boot.json`.
4. Everything else starts at the same time, and nothing waits for the network to
   be online.

The first start creates the partitions: 4 GB for the system, the rest of the card
for settings and libraries (label `hbdata`, mounted at `/persist`). On cards
smaller than 8 GB, the system partition fills the card.

## Settings area

Folders that have to survive an update or a restart with the RAM overlay are
listed in `/usr/lib/hifiberry/persist.d/*.conf`, one absolute path per line. They
are kept in `/persist/state` and mounted at their usual place. A package that
stores data elsewhere ships a file of its own there.

## RAM overlay

Off by default; needs more than 1 GB of RAM. With it, the system partition is
never written to: changes go to RAM and are lost at the next start. The folders
above and `/etc` are kept.

    config-overlay                        # state
    config-overlay on --restart
    config-overlay off --restart
    config-overlay maintenance --restart  # off for now, to install packages

The same switch is in the web interface under System Tools. dpkg refuses to run
while the overlay is on. Extensions can still be installed from the web
interface, which restarts the device twice. If a service fails at a start with
the overlay, the log is kept in `/persist/logs`.

## Tests

    image/scripts/check-image image/out/hifiberryos-fast.img  # also part of the build
    image/scripts/test-partitions   # first start, card sizes, power cuts
    image/scripts/test-overlay      # emulated Raspberry Pi 4 with the overlay
    image/scripts/measure-boot user@host  # start times of a running device

`test-partitions` and `test-overlay` need sudo for loop devices. The emulator has
no sound card, so `config-boot` fails there, which is expected.
`measure-boot --restarts 5` restarts the device five times and measures each start.
