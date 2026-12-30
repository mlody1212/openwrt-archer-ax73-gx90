# SPDX-License-Identifier: GPL-2.0-only
#
# Sysupgrade for the Buffalo WSR-5400AX6.
#
# CFE boots the first firmware slot of this board whenever it can. Before
# that it compares the sequence numbers that the two slots carry in their
# METADATA volumes, and copies the slot with the higher number over the other
# one. A slot without METADATA has no number: CFE overwrites it with the
# other slot. cferom, which runs first, stops for good when the first slot
# has METADATA but no readable cferam.000.
#
# So the stock firmware stays in the second slot ("stock", read-only), and
# OpenWrt is written to the first one ("firmware") in an order that leaves
# the slot without METADATA until everything else is in place:
#
#  1. erase the blocks that hold METADATA and METADATACOPY
#  2. write the image, whose two METADATA volumes are empty
#  3. check the volumes, the boot files and the rootfs
#  4. restore the configuration. As on other boards, the new firmware starts
#     with its defaults when that fails.
#  5. copy the METADATA record of the stock slot to METADATACOPY and then to
#     METADATA. Both slots have the same number then and CFE copies nothing.
#
# When step 2, 3 or 5 fails, the slot is left without METADATA and CFE
# restores the stock firmware at the next boot, which takes some minutes.
# The same procedure installs OpenWrt from an initramfs.

BUFFALO_WSR_PEB=131072
BUFFALO_WSR_PAGE=2048

# Print the numbers of the blocks that hold data of METADATA (volume 1) or
# METADATACOPY (volume 2), among the first $2 blocks of the MTD device or UBI
# image $1. The VID header is in the second page of a block.
buffalo_wsr_meta_blocks() {
	local pages=$((BUFFALO_WSR_PEB / BUFFALO_WSR_PAGE))
	local b=0 hdr

	while [ $b -lt $2 ]; do
		hdr="$(dd if="$1" bs=$BUFFALO_WSR_PAGE skip=$((b * pages + 1)) \
			count=1 2>/dev/null | hexdump -v -n 16 -e '16/1 "%02x"')"
		[ ${#hdr} = 32 ] || return 1
		case "$hdr" in
		55424921????????0000000[12]*)
			echo $b
			;;
		esac
		b=$((b + 1))
	done
}

# Erase the blocks of MTD device $1 ($2 blocks) that hold METADATA.
# flash_erase can return success without having erased, so the blocks are
# read again until none is left.
buffalo_wsr_disarm() {
	local pass=0 found b

	while found="$(buffalo_wsr_meta_blocks /dev/mtd$1 $2)"; do
		[ -n "$found" ] || return 0
		[ $pass -lt 3 ] || return 1
		pass=$((pass + 1))
		for b in $found; do
			flash_erase -q /dev/mtd$1 $((b * BUFFALO_WSR_PEB)) 1 \
				>/dev/null 2>&1
		done
	done
	return 1
}

# Check the METADATA record in file $1: a list of records that has a three
# digit sequence number
buffalo_wsr_seq() {
	local key="$(printf 'cferam.000' | bcmbca_hex)00"

	[ -n "$(bcmbca_meta_list "$1" |
		sed -n "/^$key 3[0-9]3[0-9]3[0-9]\$/p")" ]
}

# Check that CFE can boot the stock firmware in the second slot, and save
# the first page of its METADATA to file $1. The slot is read-only, which
# makes UBI attach it read-only. CFE can only restore a firmware slot from
# this one, so nothing is written without it.
buffalo_wsr_stock_metadata() {
	local mtd ubidev meta copy boot ret=1

	mtd="$(find_mtd_index stock)"
	[ -n "$mtd" ] || {
		v "Cannot find the stock firmware slot"
		return 1
	}
	[ $(($(cat /sys/class/mtd/mtd$mtd/flags) & 0x400)) = 0 ] || {
		v "The stock firmware slot is writable"
		return 1
	}
	ubidev="$(nand_find_ubi stock)"
	[ -n "$ubidev" ] || {
		ubiattach -m $mtd >/dev/null 2>&1
		ubidev="$(nand_find_ubi stock)"
	}
	[ -n "$ubidev" ] || return 1

	meta="$(nand_find_volume $ubidev METADATA)"
	copy="$(nand_find_volume $ubidev METADATACOPY)"
	boot="$(nand_find_volume $ubidev $BCMBCA_BOOTFS)"
	# The first open of the static boot file volume makes UBI check its CRC
	[ -n "$meta" ] && [ -n "$copy" ] && [ -n "$boot" ] &&
		: < /dev/$boot &&
		[ "$(cat /sys/class/ubi/$boot/corrupted)" = 0 ] &&
		dd if=/dev/$meta of="$1" bs=$BUFFALO_WSR_PAGE count=1 \
			2>/dev/null &&
		buffalo_wsr_seq "$1" &&
		[ "$(dd if=/dev/$copy bs=$BUFFALO_WSR_PAGE count=1 2>/dev/null |
			bcmbca_hex)" = "$(bcmbca_hex < "$1")" ] &&
		ret=0
	ubidetach -m $mtd
	[ $ret = 0 ] ||
		v "The second slot does not hold a stock firmware that CFE can boot"
	return $ret
}

# Write the METADATA record in file $2 to the slot attached as UBI device $1,
# to METADATACOPY first, and read both volumes back
buffalo_wsr_arm() {
	local want="$(bcmbca_hex < "$2")"
	local name vol

	for name in METADATACOPY METADATA; do
		vol="$(nand_find_volume $1 $name)"
		[ -n "$vol" ] && ubiupdatevol /dev/$vol "$2" || return 1
	done
	sync
	for name in METADATACOPY METADATA; do
		vol="$(nand_find_volume $1 $name)"
		[ "$(dd if=/dev/$vol bs=$BUFFALO_WSR_PAGE count=1 2>/dev/null |
			bcmbca_hex)" = "$want" ] || return 1
	done
}

# Check that file $1 is a firmware slot image without a sequence number
buffalo_wsr_image_ok() {
	local blocks meta

	[ "$(get_magic_long "$1")" = 55424923 ] || {
		v "Invalid image, a UBI image is required"
		return 1
	}
	[ -n "$(find_mtd_index firmware)" ] || {
		v "Cannot find the firmware slot"
		return 1
	}
	# Whole blocks, and the fwtool trailer after them
	blocks=$(($(wc -c < "$1") / BUFFALO_WSR_PEB))
	meta="$(buffalo_wsr_meta_blocks "$1" $blocks)" && [ -z "$meta" ] || {
		v "The image has a sequence number," \
			"which could make CFE overwrite the stock firmware"
		return 1
	}
}

buffalo_wsr_check_image() {
	local meta ret=0

	[ "$#" -gt 1 ] && return 1

	buffalo_wsr_image_ok "$1" || return 1
	meta="$(mktemp /tmp/buffalo-wsr-metadata.XXXXXX)" || return 1
	buffalo_wsr_stock_metadata "$meta" || ret=1
	rm -f "$meta"
	return $ret
}

buffalo_wsr_upgrade() {
	local CI_UBIPART=firmware CI_ROOTPART=rootfs CI_KERNPART=kernel
	local image="$1" meta=/tmp/buffalo-wsr-metadata
	local mtd blocks left ubidev root

	# ubiformat needs a whole number of erase blocks, drop the fwtool trailer
	fwtool -q -t -s /dev/null "$image"
	fwtool -q -t -i /dev/null "$image"

	# sysupgrade -F comes here without the checks, so they are done again.
	# An image whose trailer could not be removed is not written either.
	mtd="$(find_mtd_index firmware)"
	[ $(($(wc -c < "$image") % BUFFALO_WSR_PEB)) = 0 ] &&
		buffalo_wsr_image_ok "$image" &&
		buffalo_wsr_stock_metadata $meta &&
		sync &&
		nand_detach_ubi firmware || {
		v "Nothing was written, the running firmware boots again"
		return 1
	}
	blocks=$(($(cat /sys/class/mtd/mtd$mtd/size) / BUFFALO_WSR_PEB))

	buffalo_wsr_disarm $mtd $blocks || {
		v "Cannot remove METADATA from the firmware slot," \
			"which was not written otherwise"
		return 1
	}

	ubiformat /dev/mtd$mtd -y -q -f "$image" &&
		left="$(buffalo_wsr_meta_blocks /dev/mtd$mtd $blocks)" &&
		[ -z "$left" ] &&
		ubiattach -m $mtd &&
		ubidev="$(nand_find_ubi firmware)" &&
		bcmbca_slot_check $ubidev &&
		root="$(nand_find_volume $ubidev rootfs)" &&
		cat /dev/$root >/dev/null && {
		# The slot is complete, losing the configuration is no reason to
		# have CFE write the stock firmware over it
		nand_do_restore_config || v "Cannot restore the configuration"
		buffalo_wsr_arm $ubidev $meta && {
			v "The new firmware boots with the sequence number of the stock firmware"
			return 0
		}
	}

	# Whatever is in the slot now must not be booted
	nand_detach_ubi firmware
	buffalo_wsr_disarm $mtd $blocks ||
		v "METADATA may be left in the firmware slot"
	v "Upgrade failed. CFE restores the stock firmware at the next boot when"
	v "the firmware slot has no METADATA. Keep the power on until it is up."
	return 1
}
