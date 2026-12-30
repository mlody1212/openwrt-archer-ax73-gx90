# SPDX-License-Identifier: GPL-2.0-only
#
# b67, the open driver of the 802.11ax radios inside the BCM6750 and BCM6755. It
# is one of the PHY families of b43-next, the others are not built here.

include $(TOPDIR)/rules.mk

PKG_NAME:=b67
PKG_RELEASE:=1

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/aleferri/b43-next.git
PKG_SOURCE_DATE:=2026-12-27
PKG_SOURCE_VERSION:=bcd7743ea0c6656cee26005761323439d8a02e16
PKG_MIRROR_HASH:=93445c72bb384a6dc225f8ac201d0ff80e2611bdccae0571ee3b6cc543c4f5aa

PKG_LICENSE:=GPL-2.0-only
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=mlody1212 <kudzo51@gmail.com>
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/kernel.mk
include $(INCLUDE_DIR)/package.mk

# cfg80211 and brcmfmac are built into the kernel of this target, so mac80211 is
# the one of the kernel too, not the one of the backports (kmod-mac80211)
define KernelPackage/b67
  SUBMENU:=Wireless Drivers
  TITLE:=Radios inside the BCM6750 and BCM6755 (b67)
  URL:=https://github.com/aleferri/b43-next
  DEPENDS:=@TARGET_bcmbca_cortexa7_hwfpe +kmod-crypto-cmac \
	+kmod-lib-cordic +@DRIVER_11AX_SUPPORT \
	+TARGET_bcmbca_cortexa7_hwfpe_DEVICE_asus_rt-ax3000:b67-fwcutter \
	+!TARGET_bcmbca_cortexa7_hwfpe_DEVICE_asus_rt-ax3000:b67-firmware
  CONFLICTS:=kmod-mac80211
  KCONFIG:=CONFIG_MAC80211 \
	CONFIG_MAC80211_RC_MINSTREL=y \
	CONFIG_MAC80211_RC_DEFAULT_MINSTREL=y \
	CONFIG_MAC80211_MESH=n \
	CONFIG_MAC80211_LEDS=n \
	CONFIG_MAC80211_DEBUG_MENU=n \
	CONFIG_MAC80211_HWSIM=n
  FILES:=$(LINUX_DIR)/net/mac80211/mac80211.ko $(PKG_BUILD_DIR)/b43-next.ko
  AUTOLOAD:=$(call AutoProbe,b43-next)
  MODPARAMS.b43-next:=ax_tx=1
endef

define KernelPackage/b67/description
 Open driver of the 802.11ax radios inside the Broadcom BCM6750 and BCM6755,
 from b43-next. It is experimental. On a router other than the ASUS RT-AX55 it
 only transmits with the data of the board in /lib/firmware/b67.
endef

define Build/Compile
	+$(KERNEL_MAKE) $(PKG_JOBS) M="$(PKG_BUILD_DIR)" B43_NEXT_PHYS=ax modules
endef

$(eval $(call KernelPackage,b67))
