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

# Also the RT-AX58U v1. Only an image for RAM, not tried on a router yet. It needs no
# vendor files: Wi-Fi is not in it.
define Device/asus_rt-ax3000
  $(Device/tplink-bca)
  SOC := bcm6750
  DEVICE_VENDOR := ASUS
  DEVICE_MODEL := RT-AX3000
  DEVICE_ALT0_VENDOR := ASUS
  DEVICE_ALT0_MODEL := RT-AX58U
  DEVICE_ALT0_VARIANT := v1
  KERNEL := kernel-bin
  IMAGES :=
  DEVICE_PACKAGES := iwinfo kmod-b67 kmod-nft-offload kmod-usb-ohci kmod-usb2 kmod-usb3 \
	kmod-usb-ledtrig-usbport wireless-regdb wpad-mbedtls
endef
TARGET_DEVICES += asus_rt-ax3000
