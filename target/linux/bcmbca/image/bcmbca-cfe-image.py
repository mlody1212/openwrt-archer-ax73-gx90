#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Build the legacy CFE boot records and UBI layouts of Broadcom BCA boards.

Y3 packaging belongs to firmware-utils' y3-image, not this helper.

Subcommands:

  boot      BCM6846 boot bundle for the four-volume single-bank layout
  ubi       BCM6846 four-volume single-bank UBI image
  bootfs    boot-file volume content ("filestruct_full.bin") of boards with
            two pureUBI firmware slots, such as the BCM47622
  slot-ubi  UBI image of one such firmware slot (with ubinize)
  jffs2     JFFS2 boot partition of the TP-Link boards
  ram-elf   kernel, DTB and initramfs in one file for the "r" command of CFE,
            which starts it from RAM
  aoss      tar with the three files that the CFE of Buffalo loads by TFTP

Record list (METADATA volumes and the boot files)
-------------------------------------------------
A volume holds a list of records, all integers big endian:

  +0    be32  next      bytes from +4 up to and including data_crc,
                        i.e. 12 + len(name) + len(data) + 4
  +4    be32  data_ofs  offset of data counted from +8: 8 + len(name)
  +8    be32  data_len  len(data)
  +12   be32  hdr_crc   crc(bytes +0 .. +11)
  +16         name      ASCII, then NUL bytes
              data      data_len bytes
              data_crc  be32 crc(name + data), name including its NULs

The next record starts at +4 + next. boot and ubi end the name with NULs up
to a multiple of 4 bytes and the list with 16 zero bytes. bootfs and
slot-ubi use one NUL, no padding or alignment anywhere, and end the list
with a be32 0 (next == 0).
crc() is the CRC-32 of zlib/Ethernet (reflected, poly 0xedb88320) with init
0xffffffff and *no* final inversion, i.e. zlib.crc32(x) ^ 0xffffffff, the
same function UBI uses (ubicrc32).

Two firmware slots (bootfs, slot-ubi)
-------------------------------------
METADATA (vol 1) and METADATACOPY (vol 2) hold the same three records:
committed = "0" or "1" (1 byte), cferam.000 = 3 ASCII digits (the slot
sequence number, 000..999) and squash = "1" (rootfs is squashfs on ubiblock).
The images built here carry the safe uncommitted default (committed "0",
cferam.000 "998"), which never wins over a committed slot. To commit a slot,
rewrite both volumes with cferam.000 = "%03d" % ((seq of the running slot
+ 1) % 1000) and committed = "1".

With --empty-metadata the two volumes are left empty, for boards whose
sysupgrade fills them after the slot is written.

The boot-file volume (vol 10) holds the records cferam.000 (vendor CFE RAM),
vmlinux.lz and the DTB (e.g. 947622.dtb), sorted by name. vmlinux.lz is a
20 byte header of little endian u32 {load, entry, len(lzma), "BRCM", 0}
followed by an LZMA-alone stream; load is p_vaddr of the first PT_LOAD
segment and entry is e_entry of the kernel ELF. CFE decompresses it to
physical load & 0xffffff (below 0xf00000) and copies the DTB to 0x8000.

JFFS2 boot partition (jffs2)
----------------------------
The TP-Link boards have two firmware banks. Each begins with a JFFS2 file
system (little endian, not compressed) that holds cferam.NNN, vmlinux.lz and
the DTB; the UBI with the system follows. The boot ROM code takes the bank
with the higher NNN, and the other one if that cferam is not complete. It
skips a directory entry of version 0. mkfs.jffs2 gives that number to the first
file, so an empty file, first by name, takes it.

UBI volumes of a slot-ubi image, in this order:

  id  name                 type     size
  10  filestruct_full.bin  static   boot-file records
   1  METADATA             dynamic  1 LEB
   2  METADATACOPY         dynamic  1 LEB
   0  rootfs               dynamic  squashfs, used through ubiblock
   3  rootfs_data          dynamic  1 MiB, autoresize
"""

import argparse
import hashlib
import io
import lzma
import os
from pathlib import Path
import struct
import subprocess
import tarfile
import tempfile
import zlib


CFERAM_SHA256 = "4c68fd0a16b4b87bb8e46719e4751f0055c0217fce604ee90bf7a1c9f6852c2e"
LEB_SIZE = 126976
KERNEL_LEBS = 128

# Memory map of the BCM47622 CFE, check it before adding other SoCs
KERNEL_ADDR = 0x18000       # where the kernel is linked to run
CFE_RAM_BASE = 0xf00000     # CFE RAM, the kernel must end below it
DTB_ADDR = 0x8000
# CFE refuses DTBs above 0x7c00 bytes, but then opens them with 0x800 bytes
# of headroom, which only stays inside its 0x8000 buffer up to 0x7800 bytes.
DTB_MAX = 0x7800

JFFS2_FIRST = "1-openwrt"

# Place of the initramfs in a ram-elf image, above CFE and what it reserves
INITRD_ADDR = 0x05000000

# Entry code of a ram-elf image. CFE leaves the MMU and the caches off.
RAM_START = struct.pack(
    "<8I",
    0xf10c01c0,         # cpsid aif
    0xe3a00000,         # mov   r0, #0
    0xee070f15,         # mcr   p15, 0, r0, c7, c5, 0   I-cache invalidate
    0xf57ff04f,         # dsb   sy
    0xf57ff06f,         # isb   sy
    0xe3e01000,         # mvn   r1, #0                  no machine number
    0xe59f2000,         # ldr   r2, [pc, #0]            DTB
    0xe59ff000)         # ldr   pc, [pc, #0]            kernel


def crc(data):
    return zlib.crc32(data) ^ 0xffffffff


def records(files, align=4, tail=bytes(16)):
    result = bytearray()
    for name, data in files:
        name = name.encode("ascii") + b"\0"
        name += bytes(-len(name) % align)
        header = struct.pack(">III", 16 + len(name) + len(data),
                             8 + len(name), len(data))
        result += header + struct.pack(">I", crc(header))
        result += name + data + struct.pack(">I", crc(name + data))
    return result + tail


def slot_records(files):
    return records(files, align=1, tail=struct.pack(">I", 0))


# The state of a freshly written, not yet committed slot (as in stock images)
DEFAULT_METADATA = slot_records([("committed", b"0"), ("cferam.000", b"998"),
                                 ("squash", b"1")])


def boot_bundle(args):
    cferam = args.cferam.read_bytes()
    if hashlib.sha256(cferam).hexdigest() != CFERAM_SHA256:
        raise ValueError("CFERAM is not the supported XG6846B 1.0.38-164.255-IOP2.2 binary")
    kernel = args.kernel.read_bytes()
    if len(kernel) < 48 or kernel[36:40] != b"\x18\x28\x6f\x01":
        raise ValueError("expected an ARM zImage with appended board DTB")
    dtb = args.dtb.read_bytes()
    if not dtb.startswith(b"\xd0\x0d\xfe\xed") or not kernel.endswith(dtb):
        raise ValueError("kernel must end with the supplied board DTB")
    compressed = lzma.compress(kernel, format=lzma.FORMAT_ALONE, filters=[{
        "id": lzma.FILTER_LZMA1, "dict_size": 1 << 22,
        "lc": 1, "lp": 2, "pb": 2,
    }])
    # CFE's LZMA-alone decoder expects the actual uncompressed length.
    compressed = compressed[:5] + struct.pack("<Q", len(kernel)) + compressed[13:]
    header = struct.pack("<III4sI", 0x00200000, 0x00200000,
                         len(compressed), b"BRCM", 0)
    result = records([("cferam.000", cferam),
                      ("vmlinux.lz", header + compressed), ("96846.dtb", dtb)])
    if len(result) > KERNEL_LEBS * LEB_SIZE:
        raise ValueError("boot bundle exceeds the fixed kernel_0 reservation")
    args.output.write_bytes(result)


def ubi_image(args):
    if args.rootfs.read_bytes()[:4] != b"\x31\x18\x10\x06":
        raise ValueError("rootfs_0 must contain UBIFS")
    metadata = records([("committed", b"1"), ("cferam.000", b"999")])
    with tempfile.TemporaryDirectory(prefix="bcmbca-", dir=args.output.parent) as directory:
        tmp = Path(directory)
        (tmp / "metadata").write_bytes(metadata)
        sections = []
        for vol_id, name, kind, image, extra in [
            (0, "rootfs_0", "dynamic", args.rootfs, "vol_flags=autoresize\n"),
            (1, "METADATA", "dynamic", tmp / "metadata", f"vol_size={LEB_SIZE}\n"),
            (2, "METADATACOPY", "dynamic", tmp / "metadata", f"vol_size={LEB_SIZE}\n"),
            (10, "kernel_0", "static", args.kernel,
             f"vol_size={KERNEL_LEBS * LEB_SIZE}\n"),
        ]:
            sections.append(f"[{name}]\nmode=ubi\nimage={image.resolve()}\n"
                            f"vol_id={vol_id}\nvol_type={kind}\nvol_name={name}\n{extra}\n")
        config = tmp / "ubinize.ini"
        config.write_text("".join(sections))
        subprocess.run([args.ubinize, "-o", str(args.output), "-p", "131072",
                        "-m", "2048", "-O", "2048", "-Q", "6846", str(config)],
                       check=True)


def elf_load_entry(elf):
    """Return (p_vaddr of the first PT_LOAD, e_entry) of a 32 bit LE ELF."""
    if elf[:4] != b"\x7fELF" or elf[4:6] != b"\x01\x01":
        raise ValueError("kernel is not a 32 bit little endian ELF file")
    entry, phoff = struct.unpack_from("<II", elf, 24)
    phentsize, phnum = struct.unpack_from("<HH", elf, 42)
    for i in range(phnum):
        p_type, _, p_vaddr = struct.unpack_from("<III", elf,
                                                phoff + i * phentsize)
        if p_type == 1:                                 # PT_LOAD
            return p_vaddr, entry
    raise ValueError("kernel ELF has no PT_LOAD segment")


def vmlinux_lz(lzma_data, load, entry):
    props, _, size = struct.unpack_from("<BIQ", lzma_data)
    if props >= 9 * 5 * 5 or size >> 32:
        raise ValueError("kernel must be an LZMA-alone stream with the size "
                         "in its header")
    phys = load & 0xffffff
    if phys < 2 * DTB_ADDR:
        raise ValueError(f"kernel load address {load:#x} overlaps the DTB at "
                         f"{DTB_ADDR:#x}")
    if phys + size > CFE_RAM_BASE:
        raise ValueError(f"kernel ({size} bytes at {phys:#x}) overlaps CFE RAM "
                         f"at {CFE_RAM_BASE:#x}")
    return struct.pack("<III4sI", load, entry, len(lzma_data), b"BRCM", 0) \
        + lzma_data


def bootfs(args):
    dtb = args.dtb.read_bytes()
    if len(dtb) > DTB_MAX:
        raise ValueError(f"DTB is {len(dtb)} bytes, CFE takes at most {DTB_MAX}")
    cferam = args.cferam.read_bytes()
    # Rescue lives in cferam, a broken one in the newest slot can't be
    # recovered. Only take the builds the device lists.
    if hashlib.sha256(cferam).hexdigest() not in args.cferam_sha256:
        raise ValueError(f"{args.cferam} is not a supported cferam.000 build")
    load, entry = elf_load_entry(args.elf.read_bytes())
    files = {"cferam.000": cferam,
             "vmlinux.lz": vmlinux_lz(args.kernel.read_bytes(), load, entry),
             args.dtb_name: dtb}
    args.output.write_bytes(slot_records(sorted(files.items())))


def jffs2(args):
    dtb = args.dtb.read_bytes()
    if len(dtb) > DTB_MAX:
        raise ValueError(f"DTB is {len(dtb)} bytes, CFE takes at most {DTB_MAX}")
    cferam = args.cferam.read_bytes()
    if hashlib.sha256(cferam).hexdigest() not in args.cferam_sha256:
        raise ValueError(f"{args.cferam} is not a supported cferam.000 build")
    load, entry = elf_load_entry(args.elf.read_bytes())
    files = {JFFS2_FIRST: b"",
             f"cferam.{args.sequence:03d}": cferam,
             "vmlinux.lz": vmlinux_lz(args.kernel.read_bytes(), load, entry),
             args.dtb_name: dtb}
    if min(files) != JFFS2_FIRST:
        raise ValueError(f"{JFFS2_FIRST} is not the first file")
    with tempfile.TemporaryDirectory(dir=args.output.parent) as directory:
        root = Path(directory) / "root"
        root.mkdir(mode=0o755)
        for name, data in files.items():
            (root / name).write_bytes(data)
            (root / name).chmod(0o644)
        subprocess.run([args.mkfs_jffs2, "--pad", "--little-endian",
                        "--squash-uids", "-e", args.peb_size, "-m", "none",
                        "-n", "-d", str(root), "-o", str(args.output)],
                       check=True)


def fdt_set_initrd(dtb, start, end):
    """Add linux,initrd-start and linux,initrd-end to the /chosen node."""
    magic, _, ofs_struct, ofs_strings, ofs_rsv, version = struct.unpack_from(">6I", dtb)
    if magic != 0xd00dfeed or version < 17:
        raise ValueError("not a device tree blob")
    boot_cpu, strings_size, struct_size = struct.unpack_from(">3I", dtb, 28)
    body = dtb[ofs_struct:ofs_struct + struct_size]
    strings = dtb[ofs_strings:ofs_strings + strings_size]
    pos = depth = 0
    while True:
        token, = struct.unpack_from(">I", body, pos)
        pos += 4
        if token == 1:                                  # FDT_BEGIN_NODE
            nul = body.index(b"\0", pos)
            name, pos = body[pos:nul], (nul + 4) & ~3
            depth += 1
            if depth == 2 and name == b"chosen":
                break
        elif token == 2:                                # FDT_END_NODE
            depth -= 1
        elif token == 3:                                # FDT_PROP
            pos += 8 + ((struct.unpack_from(">I", body, pos)[0] + 3) & ~3)
        elif token != 4:                                # not FDT_NOP
            raise ValueError("the device tree has no /chosen node")
    props = b""
    for name, value in ("linux,initrd-start", start), ("linux,initrd-end", end):
        props += struct.pack(">4I", 3, 4, len(strings), value)
        strings += name.encode() + b"\0"
    body = body[:pos] + props + body[pos:]
    rsv_end = ofs_rsv
    while any(dtb[rsv_end:rsv_end + 16]):
        rsv_end += 16
    rsv = dtb[ofs_rsv:rsv_end + 16]
    ofs_struct = 40 + len(rsv)
    ofs_strings = ofs_struct + len(body)
    return struct.pack(">10I", magic, ofs_strings + len(strings), ofs_struct,
                       ofs_strings, 40, 17, 16, boot_cpu, len(strings),
                       len(body)) + rsv + body + strings


def ram_elf(args):
    """Put kernel, DTB and initramfs into one ELF with physical addresses."""
    elf = args.elf.read_bytes()
    _, entry = elf_load_entry(elf)
    phoff = struct.unpack_from("<I", elf, 28)[0]
    phentsize, phnum = struct.unpack_from("<HH", elf, 42)
    segments = []
    for i in range(phnum):
        p_type, ofs, _, p_paddr, filesz, memsz = struct.unpack_from(
            "<6I", elf, phoff + i * phentsize)
        if p_type != 1:                                 # not PT_LOAD
            continue
        # The linker script gives the load address as a virtual one too. It is
        # not p_vaddr: the exception vectors run at another address.
        phys = p_paddr & 0xfffffff
        if phys < 2 * DTB_ADDR:
            raise ValueError(f"kernel segment at {phys:#x} overlaps the DTB")
        segments.append((phys, elf[ofs:ofs + filesz], memsz))
    entry &= 0xfffffff

    if args.dtb:
        dtb = args.dtb.read_bytes()
        if args.initrd:
            initrd = args.initrd.read_bytes()
            segments.append((INITRD_ADDR, initrd, len(initrd)))
            dtb = fdt_set_initrd(dtb, INITRD_ADDR, INITRD_ADDR + len(initrd))
        # Behind the kernel and its BSS: the entry code, the two addresses it
        # loads and the DTB, 8 bytes aligned
        start = max(phys + memsz for phys, _, memsz in segments
                    if phys < CFE_RAM_BASE) + 0xfff & ~0xfff
        code = RAM_START + struct.pack("<2I", start + len(RAM_START) + 8, entry)
        segments.append((start, code + dtb, len(code) + len(dtb)))
        entry = start

    segments.sort()
    for phys, _, memsz in segments:
        if phys < CFE_RAM_BASE < phys + memsz:
            raise ValueError(f"a segment ends at {phys + memsz:#x}, "
                             f"CFE RAM is at {CFE_RAM_BASE:#x}")
    ofs = 0x1000
    headers = data = b""
    for phys, content, memsz in segments:
        headers += struct.pack("<8I", 1, ofs, phys, phys, len(content), memsz,
                               7, 0x1000)
        content += bytes(-len(content) % 0x1000)
        data += content
        ofs += len(content)
    # CFE wants a section table, behind the segments an empty one does
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    header = ident + struct.pack("<HHIIIIIHHHHHH", 2, 40, 1, entry, 52, ofs,
                                 0x05000200, 52, 32, len(segments), 40, 1, 0)
    args.output.write_bytes((header + headers).ljust(0x1000, b"\0") + data
                            + bytes(40))


def aoss(args):
    """Put kernel, DTB and initramfs into a tar, with the names CFE asks for."""
    kernel = args.kernel.read_bytes()
    dtb = args.dtb.read_bytes()
    if len(dtb) > DTB_MAX:
        raise ValueError(f"DTB is {len(dtb)} bytes, CFE takes at most {DTB_MAX}")
    end = KERNEL_ADDR + len(kernel)
    if end > CFE_RAM_BASE:
        raise ValueError(f"the kernel ends at {end:#x}, CFE RAM is at {CFE_RAM_BASE:#x}")
    # One segment with the plain kernel, at the address it has from flash
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    elf = ident + struct.pack("<HHIIIIIHHHHHH", 2, 40, 1, KERNEL_ADDR, 52, 0,
                              0x05000000, 52, 32, 1, 40, 0, 0)
    elf += struct.pack("<8I", 1, 0x1000, KERNEL_ADDR, KERNEL_ADDR, len(kernel),
                       len(kernel), 7, 0x1000)
    files = {".dtb": dtb, "_ramdisk": args.initrd.read_bytes(),
             "_vmlinux": elf.ljust(0x1000, b"\0") + kernel}
    with tarfile.open(args.output, "w", format=tarfile.USTAR_FORMAT) as tar:
        for suffix, data in files.items():
            info = tarfile.TarInfo(args.name + suffix)
            info.size = len(data)
            info.mtime = int(os.environ.get("SOURCE_DATE_EPOCH", 0))
            tar.addfile(info, io.BytesIO(data))


def slot_ubi(args):
    with tempfile.TemporaryDirectory(dir=args.output.parent) as directory:
        tmp = Path(directory)
        (tmp / "metadata").write_bytes(DEFAULT_METADATA)
        metadata = ("vol_size=1KiB" if args.empty_metadata
                    else f"image={tmp / 'metadata'}")
        volumes = [
            (10, "filestruct_full.bin", "static", f"image={args.bootfs}"),
            (1, "METADATA", "dynamic", metadata),
            (2, "METADATACOPY", "dynamic", metadata),
            (0, "rootfs", "dynamic", f"image={args.rootfs}"),
            (3, "rootfs_data", "dynamic",
             "vol_size=1MiB\nvol_flags=autoresize"),
        ]
        config = tmp / "ubinize.ini"
        config.write_text("".join(
            f"[{name}]\nmode=ubi\nvol_id={vol_id}\nvol_type={vol_type}\n"
            f"vol_name={name}\n{extra}\n"
            for vol_id, name, vol_type, extra in volumes))
        cmd = ["ubinize", "-o", str(args.output), "-p", args.peb_size,
               "-m", args.page_size]
        if os.environ.get("SOURCE_DATE_EPOCH"):
            cmd += ["-Q", os.environ["SOURCE_DATE_EPOCH"]]
        subprocess.run(cmd + [str(config)], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    boot = commands.add_parser("boot", help="BCM6846 boot bundle")
    boot.add_argument("--kernel", type=Path, required=True)
    boot.add_argument("--dtb", type=Path, required=True)
    boot.add_argument("--cferam", type=Path, required=True)
    boot.add_argument("--output", type=Path, required=True)
    boot.set_defaults(func=boot_bundle)
    ubi = commands.add_parser("ubi", help="BCM6846 single-bank UBI image")
    ubi.add_argument("--kernel", type=Path, required=True)
    ubi.add_argument("--rootfs", type=Path, required=True)
    ubi.add_argument("--ubinize", required=True)
    ubi.add_argument("--output", type=Path, required=True)
    ubi.set_defaults(func=ubi_image)
    p = commands.add_parser("bootfs", help="boot-file volume of a slot")
    p.add_argument("--kernel", type=Path, required=True,
                   help="LZMA-alone kernel image")
    p.add_argument("--elf", type=Path, required=True,
                   help="kernel ELF (load/entry)")
    p.add_argument("--dtb", type=Path, required=True, help="device tree blob")
    p.add_argument("--dtb-name", required=True,
                   help="file name CFE looks up, e.g. 947622.dtb")
    p.add_argument("--cferam", type=Path, required=True,
                   help="vendor cferam.000")
    p.add_argument("--cferam-sha256", nargs="+", required=True,
                   help="SHA-256 of the cferam.000 builds known to work")
    p.add_argument("-o", "--output", type=Path, required=True)
    p.set_defaults(func=bootfs)
    p = commands.add_parser("slot-ubi", help="UBI image of a firmware slot")
    p.add_argument("--bootfs", type=Path, required=True,
                   help="output of 'bootfs'")
    p.add_argument("--rootfs", type=Path, required=True,
                   help="squashfs image")
    p.add_argument("--peb-size", required=True, help="ubinize -p")
    p.add_argument("--page-size", required=True, help="ubinize -m")
    p.add_argument("--empty-metadata", action="store_true",
                   help="leave METADATA and METADATACOPY empty")
    p.add_argument("-o", "--output", type=Path, required=True)
    p.set_defaults(func=slot_ubi)
    p = commands.add_parser("jffs2", help="JFFS2 boot partition (TP-Link)")
    p.add_argument("--kernel", type=Path, required=True,
                   help="LZMA-alone kernel image")
    p.add_argument("--elf", type=Path, required=True,
                   help="kernel ELF (load/entry)")
    p.add_argument("--dtb", type=Path, required=True, help="device tree blob")
    p.add_argument("--dtb-name", required=True,
                   help="file name CFE looks up, e.g. 963178.dtb")
    p.add_argument("--cferam", type=Path, required=True,
                   help="vendor cferam.000")
    p.add_argument("--cferam-sha256", nargs="+", required=True,
                   help="SHA-256 of the cferam.000 builds known to work")
    p.add_argument("--sequence", type=int, choices=range(1, 1000),
                   metavar="1..999", required=True, help="NNN of cferam.NNN")
    p.add_argument("--peb-size", required=True, help="mkfs.jffs2 -e")
    p.add_argument("--mkfs-jffs2", default="mkfs.jffs2")
    p.add_argument("-o", "--output", type=Path, required=True)
    p.set_defaults(func=jffs2)
    p = commands.add_parser("ram-elf", help="kernel to start from RAM")
    p.add_argument("--elf", type=Path, required=True, help="kernel ELF")
    p.add_argument("--dtb", type=Path, help="device tree blob; without it load "
                   "one with the \"ldt\" command before")
    p.add_argument("--initrd", type=Path, help="initramfs that is not in the "
                   "kernel, needs --dtb")
    p.add_argument("-o", "--output", type=Path, required=True)
    p.set_defaults(func=ram_elf)
    p = commands.add_parser("aoss", help="files for the TFTP boot of Buffalo")
    p.add_argument("--kernel", type=Path, required=True, help="arch/arm/boot/Image")
    p.add_argument("--dtb", type=Path, required=True, help="device tree blob")
    p.add_argument("--initrd", type=Path, required=True, help="initramfs")
    p.add_argument("--name", required=True, help="start of the file names")
    p.add_argument("-o", "--output", type=Path, required=True)
    p.set_defaults(func=aoss)
    args = parser.parse_args()
    try:
        args.func(args)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"bcmbca-cfe-image: {error}\n")


if __name__ == "__main__":
    main()
