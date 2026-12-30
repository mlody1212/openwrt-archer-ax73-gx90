# SPDX-License-Identifier: GPL-2.0-only

define Device/bcm6755
  SOC := bcm6755
  DEVICE_DTS_DIR := ../dts
  KERNEL_DEPENDS = $$(wildcard ../dts/$$(DEVICE_DTS).dts) $$(CFE_RAM_FILE) $(CFE_IMAGE)
  # Needs the vendor cferam.000, which buildbots don't have
  DEFAULT := n
  KERNEL_NAME := Image
  # 4 MiB dictionary, as in the vendor kernels
  KERNEL := kernel-bin | lzma -d22 | cfe-bootfs
  FILESYSTEMS := squashfs
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGES := factory.bin sysupgrade.bin
  IMAGE/factory.bin := cfe-ubi | cfe-wfi-tag | check-size
  IMAGE/sysupgrade.bin := cfe-ubi | append-metadata | check-size
  # CFE tries "<boardId>.dtb" first and falls back to this
  CFE_DTB_NAME := 947622.dtb
  CFE_WFI_CHIP_ID := 0x47622
  # NAND with 128 KiB blocks
  CFE_WFI_FLASH_TYPE := 3
endef

define Device/asus_rt-ax55
  $(Device/bcm6755)
  DEVICE_VENDOR := ASUS
  DEVICE_MODEL := RT-AX55
  # cferam.000 of the stock firmware 3.0.0.4.386_53370
  CFE_RAM_SHA256 := 25d323fe50ed59f2b2f62096dabae93c563b39a8f2123bf005155d6fa250dc06
  # Leaves CFE its 8 spare good blocks and room for bad ones in the 408
  # block firmware slot
  IMAGE_SIZE := 50432k
endef
TARGET_DEVICES += asus_rt-ax55

# The CFE of TP-Link takes the boot files from JFFS2, and its web page only takes
# images signed by TP-Link. OpenWrt starts from RAM first (initramfs) and then
# installs itself with sysupgrade, into the first of the two banks.
define Device/tplink-bca
  DEVICE_VENDOR := TP-Link
  DEVICE_DTS_DIR := ../dts
  KERNEL_DEPENDS = $$(wildcard ../dts/$$(DEVICE_DTS).dts ../dts/*.dtsi) $(CFE_IMAGE)
  # Needs the vendor cferam.000, which buildbots don't have
  DEFAULT := n
  KERNEL_NAME := Image
  KERNEL := kernel-bin | lzma -d22 | cfe-jffs2
  KERNEL_INITRAMFS := cfe-ram-elf
  KERNEL_INITRAMFS_SUFFIX := .elf
  KERNEL_SIZE := 8192k
  FILESYSTEMS := squashfs
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGES := sysupgrade.bin
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  # Higher than any number the vendor's firmware has reached
  CFE_SEQUENCE := 900
endef

define Device/tplink_archer-ax73-v1
  $(Device/tplink-bca)
  SOC := bcm6750
  DEVICE_MODEL := Archer AX73
  DEVICE_VARIANT := v1
  CFE_DTB_NAME := 963178.dtb
  # cferam.000 of the firmware 1.3.6 Build 20240407 (EU)
  CFE_RAM_SHA256 := 467c47330efc615856d5ae84139ed7559a6a709a40b336626c25f264122b3a13
  DEVICE_PACKAGES := bcm43684-firmware iwinfo kmod-b67 kmod-nft-offload \
	kmod-usb-ohci kmod-usb2 kmod-usb3 kmod-usb-ledtrig-usbport \
	wireless-regdb wpad-mbedtls
endef
TARGET_DEVICES += tplink_archer-ax73-v1

# Only an image for RAM, it does not install itself yet
define Device/tplink_archer-gx90-v1
  $(Device/tplink-bca)
  SOC := bcm6755
  DEVICE_MODEL := Archer GX90
  DEVICE_VARIANT := v1
  KERNEL := kernel-bin
  IMAGES :=
  DEVICE_PACKAGES := bcm43684-firmware bcm5499x-firmware iwinfo kmod-b67 \
	kmod-nft-offload kmod-usb-ohci kmod-usb2 kmod-usb3 \
	kmod-usb-ledtrig-usbport wireless-regdb wpad-mbedtls
endef
TARGET_DEVICES += tplink_archer-gx90-v1

define Device/buffalo_wsr-5400ax6
  $(Device/bcm6755)
  SOC := bcm6750
  KERNEL_DEPENDS = $$(wildcard ../dts/$$(DEVICE_DTS).dts ../dts/*.dtsi) $$(CFE_RAM_FILE) $(CFE_IMAGE)
  CFE_DTB_NAME := 963178.dtb
  DEVICE_VENDOR := Buffalo
  DEVICE_MODEL := WSR-5400AX6
  # Started from RAM first, sysupgrade installs from there
  KERNEL_INITRAMFS := kernel-bin | cfe-aoss WSR-5400AX6
  KERNEL_INITRAMFS_SUFFIX := -aoss.tar
  # flash_erase, for sysupgrade
  DEVICE_PACKAGES := nand-utils
  # cferam.000 of the stock firmware 1.09
  CFE_RAM_SHA256 := ddfb32737997506d429fac15bdf9abe825edbbe2322a72b290db30d5df0ef109
  # CFE rescue is not tested on this board
  IMAGES := sysupgrade.bin
  # No sequence number: sysupgrade copies that of the stock firmware
  IMAGE/sysupgrade.bin := cfe-ubi empty-metadata | append-metadata | check-size
  # Leaves 64 of the 944 blocks of the firmware slot to UBI and to bad blocks
  IMAGE_SIZE := 112640k
endef
TARGET_DEVICES += buffalo_wsr-5400ax6
