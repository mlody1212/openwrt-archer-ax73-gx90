# TP-Link Archer AX73 v1 and Archer GX90 v1 - experimental OpenWrt

> **Experimental, for testing only.** Not everything works yet and it is not stable. It still needs a lot of debugging,
> testing and patches. For now it is not recommended as your daily or main router.

OpenWrt for two TP-Link routers with Broadcom BCA chips:

- **Archer AX73 v1** (AX5400): BCM6750, a BCM63178 with three Cortex-A7 cores
- **Archer GX90 v1** (AX6600): BCM6755, a BCM47622 with four Cortex-A7 cores

It is OpenWrt's pull request [#27323](https://github.com/openwrt/openwrt/pull/27323) by Ho Jie Feng, which adds the
target `bcmbca`, at `de7a46674a`, with the two routers on top. Linux is 6.18.67.

It is for people who want to help or to port another router. You need a serial console to install it, and you should be
able to recover the router without this page. There are only sources here: no images and no vendor files
([FIRMWARE.md](FIRMWARE.md)).

**Tested on 27 December 2026** on one Archer AX73 v1 and one Archer GX90 v1, for hours and not for weeks:

- both: a build from a fresh clone, NAT in both directions, and an access point on 5 GHz with WPA2 and one client, an
  Archer AX6000
- AX73: `sysupgrade` with the settings kept, and an access point on 2.4 GHz with the same client
- GX90: NAT in both directions at the same time, UDP, 120 connections at once, and the sockets switched off and on under
  load

Report problems here, not to OpenWrt. The most useful things are the router and its version, what you did, and the
output of `dmesg` and `logread`. Take out MAC addresses, serial numbers and passwords first.

---

## What works

| | Archer AX73 v1 | Archer GX90 v1 |
|---|---|---|
| Cores, console, restart, watchdog | yes, 3 | yes, 4 |
| LAN | yes, 1 Gb/s | yes, 1 Gb/s, one socket tried |
| WAN | yes, 1 Gb/s | yes, 2.5 Gb/s: up to 2.1 Gb/s into the router and 2.3 Gb/s out of it |
| NAT with hardware flow offloading | 940 Mb/s both ways, a quarter of one core | 940 Mb/s both ways, a quarter of one core |
| Flash | yes, OpenWrt in the first bank | read only, OpenWrt starts from RAM |
| 5 GHz, BCM43684 | access point: 912 Mb/s to a client, 906 Mb/s from it (80 MHz) | access point, only channel 100 and up: 1480 Mb/s to a client, 1444 Mb/s from it (160 MHz), 1077 and 954 Mb/s at 80 MHz |
| 2.4 GHz, in the main chip | access point: 226 Mb/s to a client, 237 Mb/s from it (20 MHz, 10 dBm for each antenna) | access point: 221 Mb/s to a client, 202 Mb/s from it (20 MHz, 10 dBm for each antenna) |
| Second 5 GHz radio, in the BCM6755 | - | the driver finds it, switched off for now |
| USB | the controllers start | yes: USB 3.0 at 303 MB/s, USB 2.0 at 36 MB/s |
| LEDs | yes | no |
| Buttons | yes | reset, Wi-Fi and WPS; the LED button not yet |
| Temperature | yes | yes |

**Flow offloading** is off by default, as everywhere in OpenWrt. Switch it on in LuCI under Network, Firewall, "Flow
offloading type: Hardware". It is for IPv4 TCP and UDP between the LAN sockets and the WAN socket, without VLAN or
PPPoE on the WAN. All other traffic goes through the software. The four LAN sockets of the GX90 share a link of 1 Gb/s
to the chip, so its 2.5G socket cannot give them more than that together.

The access points were on the air for about a minute each: the AX73 on channel 36 at 80 MHz and on channel 6, the GX90 on
channel 100. The client was next to the router, so nothing is known about the range.

**Keep USB 3.0 hubs and network cards away from the router** when you test 2.4 GHz. A hub on the same desk made the AX73
miss many beacons of the networks around, and the speed fell to between 99 and 178 Mb/s. With the hub on, the GX90 sent
one beacon in four tries: its radio took the noise for other transmitters and waited.

**The radios inside the main chips** use the free driver `b67`, which is being written in
[b43-next](https://github.com/aleferri/b43-next) for the ASUS RT-AX55. The changes for these two routers are in
`package/kernel/b67/patches`. It takes the power control from the board data of the router and does not transmit without
them, so do not copy those files from one model to another.

**Channels of the GX90:** a filter on the board keeps the lower channels out of this radio, they belong to the second
one, which has no driver yet. Channels 100 to 144 need radar detection. In Europe the radio listens for one minute before
it starts at 80 MHz on channel 100, and for ten minutes at 160 MHz, because of the weather radars.

## What does not work yet

- **GX90:** the second 5 GHz radio, which was not on the air yet. Installing OpenWrt into the flash, the LEDs and the LED
  button.
- **Flow offloading in hardware** for IPv6, PPPoE and VLANs.

Not tried on these routers: WPA3, many clients, long runs, and on the AX73 also 160 MHz, radar detection and a USB disk
with this version.

## Building

You need what OpenWrt needs on a Linux host, and also `curl` and `unsquashfs` (squashfs-tools). One command does all of
it for one router, `ax73` or `gx90`:

```sh
git clone <this repository> openwrt && cd openwrt
tplink-bca/build.sh ax73
```

It gets the vendor files from the vendors' own servers and checks them ([FIRMWARE.md](FIRMWARE.md)): 190 MB for the AX73,
920 MB for the GX90. Then it gets the feeds, sets the configuration and builds. To change the configuration, run
`make menuconfig` and then the command again. It takes about 20 GB of disk space, and the first time a while: 37 minutes
here with five threads.

The images are in `bin/targets/bcmbca/cortexa7_hwfpe/`:

- `...-tplink_archer-ax73-v1-initramfs.elf`: all of OpenWrt in one file, starts from RAM and writes nothing
- `...-tplink_archer-ax73-v1-squashfs-sysupgrade.bin`: for the flash. There is none for the GX90 yet.

## Starting it from RAM

Do this first. It leaves the router as it is: without power it is back to what it had.

1. Connect a serial console at 3.3 V, 115200 baud, 8N1. The pads are on the board, so the case has to come off. Where
   they are on the AX73 is in the
   [hardware notes of ax73-root-toolkit](https://github.com/gen1nya/ax73-root-toolkit/blob/HEAD/docs/01-hardware.md).
   Check them with a multimeter before you connect anything.
2. Connect the PC to LAN socket 1, give it the address 192.168.0.100/24, and serve the `.elf` with a TFTP server. On
   Linux, as root (CARD is the network card, FOLDER holds the file):

   ```sh
   nmcli device set CARD managed no    # or NetworkManager takes the address away when the link goes down
   ip addr add 192.168.0.100/24 dev CARD && ip link set CARD up
   dnsmasq --no-daemon --conf-file=/dev/null --port=0 --user=root --bind-interfaces \
       --listen-address=192.168.0.100 --enable-tftp --tftp-root=FOLDER
   ```

3. Switch the router on and press a key when CFE offers it, within a second. At the `CFE>` prompt:

   ```
   r 192.168.0.100:openwrt-bcmbca-cortexa7_hwfpe-tplink_archer-ax73-v1-initramfs.elf
   ```

   For the GX90 it is the file with `archer-gx90-v1` in its name.

Press Enter on the console for a shell. Started this way the 5 GHz radio works with the default calibration and a default
MAC address: it reads its settings before OpenWrt can put those of your router in. From the flash it gets them in time.

**In CFE use only `r` and `help`.** A wrong `w`, `f` or `e` overwrites the boot loader, and then only a programmer for
the flash chip helps.

## Installing it (AX73 only)

The flash has two banks with a complete system each, and the boot loader starts the newer one. OpenWrt uses the first
bank. The second one keeps TP-Link's firmware and is read-only in OpenWrt, like the boot loader and the data of your
router (MAC address, calibration). The boot loader falls back to it when the first bank is not complete.

1. Make sure that the second bank has TP-Link's firmware. Sysupgrade checks that and refuses otherwise.
2. Start OpenWrt from RAM, copy the `sysupgrade.bin` to `/tmp` and run `sysupgrade -n /tmp/...-sysupgrade.bin`.

From then on `sysupgrade` or LuCI does it.

**Back to TP-Link's firmware:** `mtd erase bootfs && reboot` in OpenWrt. The boot loader then starts the second bank.

## First start

OpenWrt has the address 192.168.1.1, `root` has no password, and the Wi-Fi is off. Set a password first. To turn the
Wi-Fi on, open Network, Wireless, Edit in LuCI, set your country under Advanced Settings and a key under Wireless
Security, and then press Enable. The country is needed: without one the channels of the GX90 may not be used for an
access point, and on the AX73 only channels 36 to 48 may.

## Adding your router

Other routers with the BCM6750 or the BCM6755 are welcome here. The kernel patches are for the chips and not for single
boards, so a new router should need little more than the files of its own board. In one tree a fix helps all of the
routers, and OpenWrt and Linux get one set of patches instead of several that do nearly the same.

1. **Open an issue first**, with the router, its version and the boot log from the serial console. Somebody may be
   working on it already. Take out MAC addresses, serial numbers and passwords.
2. **Copy the whole flash** before you change anything, and keep the copy to yourself. The calibration of the radios in
   it exists only once.
3. **Add the board.** The ASUS RT-AX3000 is an example with everything in
   [one commit](https://github.com/mlody1212/openwrt-archer-ax73-gx90/commit/231d6353dd):
   - its device tree in `target/linux/bcmbca/dts/`, on top of `bcm6750.dtsi`. For the BCM6755 look at the one of the GX90.
   - its image in `target/linux/bcmbca/image/cortexa7_hwfpe.mk`
   - its sockets and LEDs in `target/linux/bcmbca/base-files/etc/board.d/`
   - its configuration in `tplink-bca/profiles/`

   How a board is wired is in the board table of the vendor's GPL code: `boardparms_63178.c` for the BCM6750,
   `boardparms_47622.c` for the BCM6755.
4. **Start it from RAM only**, with all of the flash read-only in the device tree, until the network works and you know
   how to recover the router.
5. **Send a pull request** and write what you tested on your router. Your commits keep your name.

Two rules for `main`:

- Changes to what the routers share, like the drivers for Ethernet, the switch and the Wi-Fi, start in a branch of their
  own. They go into `main` after a test on the routers that are here already.
- No vendor firmware, no images and no copies of a flash, see [FIRMWARE.md](FIRMWARE.md).

Other routers with the chip of the AX73:

- ASUS RT-AX3000, also sold as the RT-AX58U v1: starts from RAM, in the branch
  [`rt-ax3000`](https://github.com/mlody1212/openwrt-archer-ax73-gx90/tree/rt-ax3000). Its owner tested it in
  [issue 1](https://github.com/mlody1212/openwrt-archer-ax73-gx90/issues/1).
- Buffalo WSR-5400AX6: starts from RAM, see
  [pull request 2](https://github.com/mlody1212/openwrt-archer-ax73-gx90/pull/2).
- Netgear RAX50v2: has [a port of its own](https://github.com/negrusti/RAX50v2).
- TP-Link VX220-G2u: a DSL router with a BCM63177 of the same family. Its DSL part has no driver.

What is there for the chips:

- `target/linux/bcmbca/dts/bcm6750.dtsi`: what is missing for the BCM6750 in Linux
- `target/linux/bcmbca/dts/bcm47622-pcie-usb.dtsi`: PCIe and USB of the BCM47622 and BCM6755
- `target/linux/bcmbca/patches-6.18/786-*`, `791-*` to `796-*`: power domains, LEDs, switch, USB, PCIe, Ethernet

## Where the code comes from

- The target, the drivers of the BCM47622 and much else: Ho Jie Feng and the others in pull request #27323.
- The Ethernet driver of the BCM6750 with flow offloading: Wadim Mueller and the
  [RAX50v2 port](https://github.com/negrusti/RAX50v2). Added here: a transmit ring for each port of the switch.
- The driver `b67` of the radios inside the BCM6750 and BCM6755: Ho Jie Feng and Alessio Ferri, in
  [b43-next](https://github.com/aleferri/b43-next). Added here: the BCM6750, and the data of other boards.
- The driver of the BCM43684 (`brcmfmac`): 74 patches from the
  [port to the Archer AX6000 and AX11000](https://github.com/mlody1212/openwrt-archer-ax6000-11000), some by Peter
  Bjursten.
- Flow offloading on the BCM6755: written here for the driver of #27323. How the packet engine works was found out by
  the RAX50v2 port.
- The rest of the two boards: this repository.

Everything is under the licences of OpenWrt and Linux (GPL-2.0).
