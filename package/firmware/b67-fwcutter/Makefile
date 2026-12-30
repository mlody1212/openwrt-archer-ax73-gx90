# SPDX-License-Identifier: GPL-2.0-only
#
# Instead of b67-firmware, for a router that has the right release of the wl
# driver in the vendor's system in its own flash.

include $(TOPDIR)/rules.mk

PKG_NAME:=b67-fwcutter
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=mlody1212 <kudzo51@gmail.com>
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/b67-fwcutter
  SECTION:=firmware
  CATEGORY:=Firmware
  TITLE:=Take the microcode for b67 out of the wl driver
  DEPENDS:=@TARGET_bcmbca +ucode +ucode-mod-digest +ucode-mod-fs +ucode-mod-struct
endef

define Package/b67-fwcutter/description
  The b67 driver needs microcode of Broadcom's release 17.10.157. This tool takes
  it out of the wl.ko of the vendor's system on the router itself, so that no
  image has to contain it.
endef

define Build/Compile
endef

define Package/b67-fwcutter/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/b67-fwcutter.uc $(1)/usr/sbin/b67-fwcutter
endef

$(eval $(call BuildPackage,b67-fwcutter))
