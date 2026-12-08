# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2014-2016,2020-2021,2023-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2021-2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>
# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022-2023 Alper Nebi Yasak <alpernebiyasak@gmail.com>
# Copyright (c) 2023-2024 Riku Viitanen <riku.viitanen@protonmail.com>

# Assemble full coreboot images, post-build (glue together with payloads).
# Actual build logic is handled via generalised rules in "mk", and we use
# functions in *this* file as defined by mkhelper config. This also applies
# to the payloads inserted here, handled via build_depend on coreboot.

# Pure shim logic basically. This file is the magic glue.
#

# mkhelper: uboot cook_config TODO: move
#
cook_uboot_config()
{
	# u-boot uses defconfigs now in lbmk
	x_ make -C "$srcdir" olddefconfig
}

# translate old names (shim)
coreboot_build_target()
{
	x_ coreboot_target_translate "$target"
}

# mkhelper: coreboot preconfig
corebootpreconfig()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	check_coreboot_util cbfstool
	check_coreboot_util ifdtool
}

# mkhelper: coreboot premake
corebootpremake()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	x_ chkvar "$srcdir" srcdir

	printf "%s\n" "${version%%-*}" > "$srcdir/.coreboot-version" || \
	    err "!mk $srcdir .coreboot-version" "corebootpremake" "$@"

	[ "$target" != "$tree" ] && \
		x_ "$mk" download "$target"; :
}

# mkhelper: coreboot cook_config
cook_coreboot_config()
{
	x_ chkvar "$srcdir" srcdir

	[ -n "$mode" ] && return 0
	[ -f "$srcdir/$cfgname" ] || return 0

	printf "CONFIG_LOCALVERSION=\"%s %s\"\n" "$projectname" "$version" \
	    >> "$srcdir/$cfgname" || \
	    err "can't write to coreboot config" cook_coreboot_config "$@"

	enable_legacy_efi_payloads

	x_ make -C "$srcdir" olddefconfig
}

# xbmk no longer builds these. users may supply them.
#
enable_legacy_efi_payloads()
{
	# MemTest86+ EFI payload
	if [ -f "efi/mt86plus.efi" ]; then
		x_ cp "efi/mt86plus.efi" "$srcdir/mt86plus.efi"
		write_coreboot_toggle "EDK2_ENABLE_MT86" "y"
	fi

	# GRUB EFI payload
	if [ -f "efi/grub.efi" ]; then
		x_ cp "efi/grub.efi" "$srcdir/grub.efi"
		write_coreboot_toggle "EDK2_ENABLE_GRUB" "y"
	fi

	# SeaBIOS CSM (ReBIOS) EFI payload
	if [ -f "efi/rebios.efi" ]; then
		x_ cp "efi/rebios.efi" "$srcdir/rebios.efi"
		write_coreboot_toggle "EDK2_ENABLE_CSM" "y"
	fi
}

write_coreboot_toggle()
{
	x_ chkvar "$srcdir" srcdir
	x_ chkvar "$cfgname" cfgname

	printf "CONFIG_%s=%s\n" "$1" "$2" >> "$srcdir/$cfgname" || \
	    err "can't write to coreboot config" write_coreboot_toggle "$@"; :
}

check_coreboot_util()
{
	e "elf/coreboot/$tree/$1" f && \
		return 0

	utilelfdir="elf/coreboot/$tree"
	utilsrcdir="src/coreboot/$tree/util/$1"

	utilmode=""
	[ -n "$mode" ] && \
		utilmode="clean"

	x_ make -C "$utilsrcdir" $utilmode -j$XBMK_THREADS $makeargs

	if [ -n "$mode" ]; then
		x_ rm -Rf "$utilelfdir"
		return 0
	elif [ -n "$mode" ] || [ -f "$utilelfdir/$1" ]; then
		return 0
	fi

	x_ mkdir -p "$utilelfdir"
	x_ cp "$utilsrcdir/$1" "$utilelfdir"

	[ "$1" = "cbfstool" ] && \
		x_ cp "$utilsrcdir/rmodtool" "$utilelfdir"; :
}

# mkhelper: coreboot mkhelper
coreboot_pad_one_byte()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	# prevent flashing an image due to padding because a full
	# one will be created late with payloads added
	#
	$if_not_skip_build pad_one_byte "$srcdir/build/coreboot.rom"
}

# mkhelper: coreboot postmake
mkcorebootbin()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	# here we actually add payloads to coreboot images
	#

	x_ chkvar "$defscan" defscan

	for y in "$defscan"/*; do
		[ -f "$y" ] || continue

		buildcfg="$y"
		$if_not_skip_build mkcorebootbin_real
	done

	$if_not_skip_build mkcoreboottar
}

mkcorebootbin_real()
{
	[ "$target" = "$tree" ] && return 0

	payload_none="n" # will be overridden later

	x_ chkvar "$xbtmp" xbtmp

	tmprom="$xbtmp/coreboot.rom"

	initmode="${buildcfg##*/}"
	displaymode="${initmode##*_}"
	if [ "$displaymode" = "$initmode" ]; then
		# blank it for "normal" or "fspgop" configs:

		displaymode=""
	fi
	initmode="${initmode%%_*}"
	cbfstool="elf/coreboot/$tree/cbfstool"

	# cbfstool option backends, if they exist
	cbfscfg="config/module/coreboot/$target/cbfs.cfg"

	elfrom="elf/coreboot/$tree/$target/$initmode"
	[ -n "$displaymode" ] && \
		elfrom="${elfrom}_$displaymode"
	elfrom="$elfrom/coreboot.rom"

	[ -n "$payload_uboot" ] && [ "$payload_uboot" != "arm64" ] && \
		err "'$target' defines bad u-boot type '$payload_uboot'" \
		    "mkcorebootbin_real" "$@"

	$if_skip_build \
		return 0

	prep_tmprom

	while read -r testpayload; do
		[ "$testpayload" = "CONFIG_PAYLOAD_EDK2=y" ] && \
			edk2_inserted="y"; : # skip inserting later on
		[ "$testpayload" = "CONFIG_PAYLOAD_NONE=y" ] && \
			payload_none="y"; :
	done < "$buildcfg" || \
	    err "can't read config (edk2) '$buildfcg'" mkcorebootbin_real "$@"

	[ "$tree" = "chromebook" ] && \
		edk2_inserted="y"; :

	if [ "$payload_none" != "y" ] && \
	    [ "$edk2_inserted" != "y" ]; then

		# if edk2_inserted=y, then we're building edk2,
		# for which lbmk does further processing. we
		# will otherwise lean entirely on coreboot.git

		cprom "custom"
		prep_tmprom
		return 0
	fi

	if [ -n "$payload_edk2" ] || [ "$edk2_inserted" = "y" ]; then
		mk_coreboot_with edk2
	fi

	[ "$edk2_inserted" = "y" ] && \
		return 0 # don't bulk-insert other payloads as in this context,
			# the coreboot build system was used for the payload;
			# so ends our post-processing on coreboot edk2 builds

	[ "$payload_seabios" = "y" ] && \
		mk_coreboot_with seabios
	[ "$payload_uboot" = "arm64" ] && \
		mk_coreboot_with uboot; :

	[ "$rom_prepared" = "n" ] && \
		printf "WARNING: no payloads configured for cb/%s\n" \
		    "$target" 1>&2; :
}

mk_coreboot_with()
{
	# add actual payload to coreboot image
	#

	add_$1 || return 0

	prep_tmprom
	rom_prepared="y"
}

prep_tmprom()
{
	# each coreboot image gets a specific payload.
	# we copy back the one without payloads, after
	#

	x_ cp "$elfrom" "$tmprom"
	unpad_one_byte "$tmprom"

	[ -f "$cbfscfg" ] && \
		dx_ add_cbfs_option "$cbfscfg"; :
}

# options for cbfs backend (as opposed to nvram/smmstore):
#
add_cbfs_option()
{
	op_name="$(printf "%s\n" "$1" | awk '{print $1}')"
	op_arg="$(printf "%s\n" "$1" | awk '{print $2}')"

	if [ -z "$op_name" ] || [ -z "$op_arg" ]; then
		return 0
	fi

	( x_ "$cbfstool" "$tmprom" remove -n "option/$op_name" 1>/dev/null \
	    2>/dev/null ) || :

	x_ "$cbfstool" "$tmprom" add-int -i "$op_arg" -n "option/$op_name"
}

# check dummy coreboot targets e.g. coreboot/edk2_chromebook
# to know how they're build. see also: edk2_fs_drivers/default
#
add_edk2()
{
	# allowed modes for edk2: libgfxinit_corebootfb, fspgop, normal

	# NOTE: "normal" removed from checks. in this setup, edk2 uses gop.
	[ "$initmode" = "vgarom" ] && return 1 # vga rom incompatible. use gop.
	[ "$initmode" = "libgfxinit" ] && [ "$displaymode" != "corebootfb" ] && \
		return 1 # text mode incompatible

	# edk2_inserted=y is set when the target specified edk2 in defconfig,

	[ "$edk2_inserted" != "y" ] && \
		cbfs "$tmprom" "$(edk2path)" "fallback/payload"

	cprom "uefi_edk2"
}

edk2path()
{
	# on non-chromebook targets, we only use one edk2 tree,
	# universal to all boards. on chromebook, we support
	# multiple edk2 payloads all under coreboot/chromebook

	edk2dir="elf/coreboot/default"
	{ [ "$payload_edk2" = "edk2_chromebook" ] || \
	  [ "$payload_edk2" = "edk2_chromebook_nohpet" ]; } && \
		edk2dir="elf/coreboot/chromebook"

	printf "%s/%s/libgfxinit_corebootfb/UEFIPAYLOAD.fd\n" \
	    "$edk2dir" "$payload_edk2"
}

# legacy targets only
add_seabios()
{
	_seabioself="elf/seabios/default/build/$initmode/bios.bin.elf"
	[ "$initmode" = "fspgop" ] && \
	    _seabioself="elf/seabios/default/build/libgfxinit/bios.bin.elf"

	cbfs "$tmprom" "$_seabioself" "fallback/payload"

	x_ "$cbfstool" "$tmprom" add-int -i 3000 -n etc/ps2-keyboard-spinup

	opexec="2"
	[ "$initmode" = "vgarom" ] && \
		opexec="0"
	x_ "$cbfstool" "$tmprom" add-int -i $opexec -n etc/pci-optionrom-exec

	x_ "$cbfstool" "$tmprom" add-int -i 0 -n etc/optionroms-checksum
	if [ "$initmode" = "libgfxinit" ] || [ "$initmode" = "fspgop" ]; then
		cbfs "$tmprom" "$seavgabiosrom" vgaroms/seavgabios.bin raw
	fi

	cprom "bios_seabios"
}

# default hardcoded here, because this is
# only for arm64 which uses that u-boot tree now
# instead of /default
add_uboot()
{
	[ -z "$uboot_config" ] && \
		uboot_config="default"

	ubootelf="elf/u-boot/default/$target/$uboot_config/u-boot.elf"
	[ ! -f "$ubootelf" ] && \
		ubootelf="${ubootelf%.elf}" # hack (fix arm64 build)

	cbfs "$tmprom" "$ubootelf" "fallback/payload"

	cprom "uefi_uboot"
}

cprom()
{
	# images not intended for use are nobin=y
	# e.g. coreboot/edk2_chromebook only exists for UEFIPAYLOAD.fd in elf/
	[ "${nobin-}" = "y" ] && \
		return 0

	pname="${1-}"
	[ -z "$pname" ] && pname="undefined"
	shift 1 2>/dev/null || :

	cpcmd="cp"

	tmpnew=""
	newrom="bin/$target/${pname}_${target}_$initmode.rom"

	[ -n "$displaymode" ] && \
		newrom="${newrom%.rom}_$displaymode.rom"

	irom="$tmprom"

	printf "Creating new %s image: '%s'\n" "$projectname" "$newrom"

	x_ mkdir -p "bin/$target"
	x_ $cpcmd "$irom" "$newrom"
}

cbfs()
{
	ccmd="add-payload"
	lzma="-c lzma"

	if [ $# -gt 3 ] && [ $# -lt 5 ]; then
		ccmd="add"
		lzma="-t $4"
	elif [ $# -gt 4 ] && [ "$5" = "0x1110000" ]; then
		ccmd="add-flat-binary" && \
		lzma="-c lzma -l 0x1110000 -e 0x1110000"
	fi

	x_ "$cbfstool" "$1" $ccmd -f "$2" -n "$3" $lzma
}

# for release files:

mkcoreboottar()
{
	# images not intended for use are nobin=y
	# e.g. coreboot/edk2_chromebook only exists for UEFIPAYLOAD.fd in elf/
	[ "${nobin-}" = "y" ] && \
		return 0 # don't tar a non-existing build

	mkrom_tarball "bin/$target"
	injectarg="nuke"

	if [ "$target" = "$tree" ] || [ "$XBMK_RELEASE" != "y" ] || \
	    [ "$release" = "n" ]; then
		injectarg="setmac ${XBMK_MAC-}"
	fi

	x_ "$mk" inject "bin/${relname}_${target}.tar.xz" $injectarg
}
