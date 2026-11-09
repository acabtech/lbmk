# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2014-2016,2020-2021,2023-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2021-2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>
# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022-2023 Alper Nebi Yasak <alpernebiyasak@gmail.com>
# Copyright (c) 2023-2024 Riku Viitanen <riku.viitanen@protonmail.com>

buildser()
{
	x_ chkvar "$serdir" serdir
	fx_ buildser_bin x_ basename -as .h "$serdir/"*.h
}

buildser_bin()
{
	[ $# -gt 0 ] || \
		err "target unspecified for: '$project'" buildser_bin "$@"; :

	[ "$project" != "pico-serprog" ] && \
	    [ "$project" != "stm32-vserprog" ] && \
		err "invalid serprog project: '$project'" buildser_bin "$@"; :

	x_ chkvar "$serx" serx
	x_ chkvar "$srcdir" sersrc

	x_ buildser_${project%-*} "$@"

	x_ mkdir -p "$srcdir/xbmk"
	x_ mv "$serx" "$srcdir/xbmk/serprog_$1.${serx##*.}"
}

buildser_pico()
{
	x_ chkvar "$picosdk" picosdk

	x_ cmake -DPICO_BOARD="$1" \
	    -DPICO_SDK_PATH="$picosdk" -B "$srcdir/build" "$srcdir"
	x_ cmake --build "$srcdir/build"
}

buildser_stm32()
{
	x_ make -C "$srcdir" libopencm3-just-make BOARD=$1
	x_ make -C "$srcdir" BOARD=$1
}

# translate old names (shim)
coreboot_build_target()
{
	x_ coreboot_target_translate "$target"
}

corebootpreconfig()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	check_coreboot_util cbfstool
	check_coreboot_util ifdtool
}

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

cook_coreboot_config()
{
	x_ chkvar "$srcdir" srcdir

	[ -n "$mode" ] && return 0
	[ -f "$srcdir/$cfgname" ] || return 0

	printf "CONFIG_LOCALVERSION=\"%s %s\"\n" "$projectname" "$version" \
	    >> "$srcdir/$cfgname" || \
	    err "can't write to coreboot config" cook_coreboot_config "$@"

	x_ make -C "$srcdir" olddefconfig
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

coreboot_pad_one_byte()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

	$if_not_skip_build pad_one_byte "$srcdir/build/coreboot.rom"
}

cook_uboot_config()
{
	# u-boot uses defconfigs now in lbmk
	x_ make -C "$srcdir" olddefconfig
}

mkcorebootbin()
{
	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 0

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

	[ "$payload_memtest" != "y" ] && \
		payload_memtest="n"
	[ "$(uname -m)" != "x86_64" ] && \
		payload_memtest="n"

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
	add_$1 || return 0

	prep_tmprom
	rom_prepared="y"
}

prep_tmprom()
{
	x_ cp "$elfrom" "$tmprom"
	unpad_one_byte "$tmprom"

	[ -f "$cbfscfg" ] && \
		dx_ add_cbfs_option "$cbfscfg"; :
}

# options for cbfs backend (as opposed to nvram/smmstore):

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
	[ "$payload_edk2" != "edk2_chromebook" ] && \
	[ "$payload_edk2" != "edk2_chromebook_nohpet" ] && \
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

	[ "$payload_memtest" = "y" ] && \
		cbfs "$tmprom" \
		    "elf/memtest86plus/default/default/noconfig/mt86plus" \
		    img/memtest; :

	cprom "bios_seabios"
}

# cros_arm hardcoded here, because this is
# only for arm64 which uses that u-boot tree now
# instead of /default
add_uboot()
{
	[ -z "$uboot_config" ] && \
		uboot_config="default"

	ubootelf="elf/u-boot/cros_arm/$target/$uboot_config/u-boot.elf"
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

# when we do ./mk -u coreboot after an update, a board may have changed to
# a variant upstream, or otherwise renamed. in some instances, we may have
# inadvertently changed the board because Kconfig will otherwise then default
# to the first board Kconfig list for src/mainboard/VENDOR. Here then, we tie
# current lbmk board names to CONFIG_BOARD_*=y and check if it changed since
# last time. WARNING: this function is a giant nightmarish HACK, like kconfig
mkcbtest()
{
	(
	x_ chkvar "$xbtmp" xbtmp

	testval=0
	cbsafe="$xbtmp/newtargetlist"
	cbsafe_final="config/data/coreboot/targets.list"

	writesafe="y"
	[ -f "$cbsafe_final" ] && writesafe="n"

	for cbhotd in config/module/coreboot/*; do
		[ -d "$cbhotd" ] || continue;

		cbmatch=""

		x_ chkvar "$cbhotd" cbhotd

		for cbhot in "$cbhotd/config/"*; do
			[ -f "$cbhot" ] || continue;

			cbtname="${cbhot#config/module/coreboot/}"
			cbtname="${cbtname%%/*}"

			cbkname="$(x_ grep CONFIG_BOARD_ "$cbhot" | \
			    grep "=y" | \
			    grep -v SPECIFIC | head -n1 | \
			    awk -F '=' '{print $1}' || \
			    err "Can't find CONFIG_BOARD in '$cbhot'")" \
			    || err "Please fix the configs for: '$cbhotd'";

			if [ -z "$cbmatch" ]; then
				x_ printf "%s:%s\n" "$cbtname" "$cbkname" >> \
				    "$cbsafe" || err "can't write to '$cbsafe'";
			fi

			[ -f "$cbsafe_final" ] && for cbchange in \
			    $(x_ grep "$cbtname:" "$cbsafe_final"); do
				[ "$cbtname:$cbkname" != "$cbchange" ] ||
					continue;

				testval=1;
				( err "'$cbhotd' name change: $cbkname" ) || :
			
				break	
			done;
			[ $testval -gt 0 ] && break;

			[ -z "$cbmatch" ] && cbmatch="$cbtname:$cbkname";
			[ "$cbtname:$cbkname" != "$cbmatch" ] && \
				err "differing boards for configs: '$cbhotd'";
		done
	done
	[ $testval -gt 0 ] || \
		x_ mv "$cbsafe" "$cbsafe_final";

	exit $testval
	) || err "Issue with configs under config/module/coreboot/"; :
}

