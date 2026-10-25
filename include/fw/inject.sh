# SPDX-License-Identifier: GPL-3.0-only

# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>
# Copyright (c) 2023-2026 Leah Rowe <leah@libreboot.org>

cbcfgsdir="config/module/coreboot"
tmpromdel="$xbmkcache/DO_NOT_FLASH"
nvmutil="util/nvmutil/nvmutil"
ifdtool="elf/coreboot/default/ifdtool"

checkvars="CONFIG_GBE_BIN_PATH ${checkvarsxbmk-} ${checkvarschk-}"

eval "`newvar archive board boarddir IFD_platform ifdprefix \
    new_mac nuke tmpromdir tree xchanged $checkvars`"

mkinject()
{
	remkdir "$tmpromdel"

	[ $# -lt 1 ] && err "No options specified" "inject" "$@"

	archive="$1";
	new_mac="xx:xx:xx:xx:xx:xx"

	[ $# -gt 1 ] && case "$2" in
	nuke)
		new_mac=""
		nuke="nuke"
		;;
	setmac)
		if [ $# -gt 2 ]; then
			new_mac="$3" && \
			[ -z "$new_mac" ] && \
				err "Empty MAC address" "inject" "$@"; :
		fi
		;;
	*)
		err "Unrecognised inject mode: '$2'" "inject" "$@" ;;
	esac

	[ "$new_mac" = "keep" ] && \
		new_mac=""

	check_release
	if check_target; then
		patch_release || return 0
	fi
	[ "$xchanged" = "y" ] && \
		remktar

	x_ rm -Rf "$tmpromdel"
}

check_release()
{
	[ -L "$archive" ] && \
		err "'$archive' is a symlink" "check_release" "$@"
	e "$archive" f missing && \
		err "'$archive' missing" "check_release" "$@"

	archivename="`basename "$archive" || err "Can't get '$archive' name"`" \
	    || err "can't get '$archive' name" "check_release" "$@"

	[ -z "$archivename" ] && \
		err "Can't determine archive name" "check_release" "$@"

	case "$archivename" in
	*_src.tar.xz)
		err "'$archive' is a src archive!" "check_release" "$@"
		;;
	grub_*|seagrub_*|custom_*|seauboot_*|seabios_*|edk2_*|bios_*|uefi_*)
		err "'$archive' is a ROM image" "check_release" "$@"
		;;
	*.tar.xz) _stripped_prefix="${archivename#*_}"
		board="${_stripped_prefix%.tar.xz}"
		;;
	*)
		err "'$archive': cannot detect board" "check_release" "$@"
		;;
	esac; :
}

check_target()
{
	x_ chkvar "$cbcfgsdir" cbcfgsdir
	x_ chkvar "$board" boarddir

	[ "$board" = "${board#serprog_}" ] || return 1

	# set boarddir with backward-compatibility for older releases
	target_name_backward_compatibility

	. "$boarddir/target.cfg" || \
	    err "Can't read '$boarddir/target.cfg'" "check_target" "$@"

	[ -z "$tree" ] && \
		err "tree unset in '$boarddir/target.cfg'" "check_target" "$@"

	x_ "$mk" -d coreboot "$tree"

	ifdtool="elf/coreboot/$tree/ifdtool"
	[ -n "$IFD_platform" ] && \
		ifdprefix="-p $IFD_platform"; :
}

# attempt to resolve target names from older releases,
# for newer versions of lbmk. apply filters based on
# old patterns used in previous releases
target_name_backward_compatibility()
{
	boarddir="$board"

	# prevent directory escape
	boarddir="${boarddir##*/}"
	boarddir="${boarddir##*.}"

	# newer lbmk revisions don't append these:
	boarddir="${boarddir%_uefi}"
	boarddir="${boarddir%_bios}"

	# older dell target names had e.g. dell9*, dell3*
	# newer ones are dell_9, dell_3*
	boarddir="${boarddir#dell}"
	# similar for hp
	boarddir="${boarddir#hp}"

	# e.g. 9020sff later became 9020_sff
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0sff,0_sff,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0usff,0_usff,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0mt,0_mt,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0cmt,0_cmt,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0usdt,0_usdt,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,0micro,0_micro,g')"
	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,0_microsecure,0_micro,g')"

	# newer target names don't label NRI at all
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_nri,,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,plibremrc,p,g')"

	# newer target names don't label FSP at all
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_vfsp,,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_fsp,,g')"

	# newer targets say _gpu_intel, not _intelgpu
	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,_intelgpu,_gpu_intel,g')"
	# for hp8460pintel translated to the new name:
	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,0pintel_,0p_gpu_intel_,g')"

	# HP Elite 3500 series
	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,pro3500series,pro_3500series,g')"

	# QEMU 32-bit was deleted, because it was the same as the 64-bit one
	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,qemu_x86_12,qemu_x86_64_12,g')" # inject unused anyway

	# t440p 4m cbfs target: modern libreboot is always 4mb on t440p
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_4mcbfs_,_,g')"

	# newer target names don't label MRC at all
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_mrc,,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,_bmrc,,g')"

	boarddir="$(printf "%s\n" "$boarddir" | \
	    sed -e 's,e6400_4mb,e6400_gpu_intel_4mb,g')"

	# inject not needed on x60/t60 anyway. just avoid error:
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,x60_16mb,x60,g')"
	boarddir="$(printf "%s\n" "$boarddir" | sed -e 's,t60_16mb,t60,g')"

	# older revisions don't prefix vendoddr/model:
	for bdfix in config/module/coreboot/*"$boarddir"*; do
		[ -d "$bdfix" ] || continue
		boarddir="${bdfix##*/}"
		break
	done

	boarddir="$cbcfgsdir/$boarddir"
}

patch_release()
{
	x_ chkvar "$tmpromdel" tmpromdel

	[ "$nuke" != "nuke" ] && \
		x_ "$mk" download "$board"

	has_hashes="n"
	tmpromdir="$tmpromdel/bin/$board"

	remkdir "${tmpromdir%"/bin/$board"}"
	x_ tar -xf "$archive" -C "${tmpromdir%"/bin/$board"}"

	for _hashes in "vendorhashes" "blobhashes"; do
		if e "$tmpromdir/$_hashes" f; then
			has_hashes="y"
			hashfile="$_hashes"

			break
		fi
	done

	readkconfig || return 1

	[ -n "$new_mac" ] && [ -n "$CONFIG_GBE_BIN_PATH" ] && \
		modify_mac; :
}

readkconfig()
{
	x_ chkvar "$xbtmp" xbtmp
	x_ chkvar "$boarddir" boarddir

	x_ rm -f "$xbtmp/cbcfg" "$xbtmp/cbcfg_full"

	fx_ copykconfig x_ find "$boarddir/config" -type f
	scankconfig "$xbtmp/cbcfg_full"

	e "$xbtmp/cbcfg" f missing && \
		return 1

	. "$xbtmp/cbcfg" || \
	    err "Can't read '$xbtmp/cbcfg'" "readkconfig" "$@"

	setvfile "$@" || return 1; :
}

copykconfig()
{
	x_ chkvar "$tree" tree
	x_ chkvar "$xbtmp" xbtmp

	x_ make -C "src/coreboot/$tree" distclean

	x_ cp -a "$1" "src/coreboot/$tree/.config"
	x_ make -C "src/coreboot/$tree" olddefconfig

	x_ cat "src/coreboot/$tree/.config" >> "$xbtmp/cbcfg_full" || \
	    err "can't write to tmpcfg" copykconfig "$@"; :
}

scankconfig()
{
	x_ chkvar "$xbtmp" xbtmp

	for cbc in $checkvars; do
		grep "$cbc" "$1" 2>/dev/null | grep -v "\$(" \
		    1>>"$xbtmp/cbcfg" || :
	done
}

modify_mac()
{
	[ "${skip_gbe_cook-}" = "y" ] && \
		return 0

	x_ chkvar "$xbtmp" xbtmp
	x_ chkvar "$tmpromdir" tmpromdir

	x_ cp "${CONFIG_GBE_BIN_PATH##*../}" "$xbtmp/gbe"

	if [ -n "$new_mac" ] && [ "$new_mac" != "restore" ]; then
		forx 'x_ make -C util/nvmutil %s' clean nvmutil
		x_ "$nvmutil" "$xbtmp/gbe" setmac "$new_mac"
	fi

	fx_ newmac x_ find "$tmpromdir" -mindepth 1 -maxdepth 1 \
	    -type f -name "*.rom"

	printf "\nThe following GbE NVM data will be written:\n"
	x_ "$nvmutil" "$xbtmp/gbe" dump | grep -v "bytes read from file" || :
}

newmac()
{
	x_ chkvar "$xbtmp" xbtmp

	e "$1" f || return 0
	xchanged="y"
	x_ "$ifdtool" $ifdprefix -i GbE:"$xbtmp/gbe" "$1" -O "$1"
}

remktar()
{
	(
	x_ cd "${tmpromdir%"/bin/$board"}"

	printf "Re-building tar archive '%s' (please wait)\n" "$archive"
	mkrom_tarball "bin/$board" 1>/dev/null

	[ -z "${CONFIG_GBE_BIN_PATH-}" ] && \
		exit 0

	[ "${skip_gbe_cook-}" = "y" ] && \
		exit 0

	printf "You can change Intel GbE MAC addresses by doing e.g.:\n"
	printf "./mk inject \"%s\" setmac 00:aa:bb:dd:ee:ff\n" "$archive"

	) || err "Cannot re-generate '$archive'" "remktar" "$@"

	mv "${tmpromdir%"/bin/$board"}/bin/${relname}_${board}.tar.xz" \
	    "$archive" || err "'$archive' -> Can't overwrite" "remktar" "$@"; :
}
