# SPDX-License-Identifier: GPL-3.0-only

# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>
# Copyright (c) 2020-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2025 Alper Nebi Yasak <alpernebiyasak@gmail.com>

cbfstool="elf/coreboot/default/cbfstool"
rmodtool="elf/coreboot/default/rmodtool"

# build locally to ensure correct
# validation of sha512sum on config metadata
#
build_sbase()
{
	[ -f "$sha512sum" ] || \
		x_ make -C "util/sbase"; :
}

newvar()
{
	while [ $# -gt 0 ]; do
		printf "%s=\"\";\n" "$1"
		shift 1
	done
}

mkrom_tarball()
{
	mkrom_arg1="${1-}"
	x_ chkvar "$mkrom_arg1" "mkrom_tarball arg1"
	x_ chkvar "${mkrom_arg1%/*}" "mkrom_tarball arg1%/*"

	update_xbmkver "$1"
	mktarball "$1" "${1%/*}/${relname}_${1##*/}.tar.xz"

	x_ rm -Rf "$1"
}

update_xbmkver()
{
	x_ chkvar "$1" "update_xbmkver arg1"

	[ -d "$1" ] || return 0;

	xbmk_sanitize_version

	if [ -z "${version-}" ] || [ -z "${versiondate-}" ]; then
		err "version and/or versiondate unset" "update_xbmkver" "$@"
	fi

	printf "%s\n" "$version" > "$1/.version" || \
	    err "can't write '$1'" "update_xbmkver" "$@"; :

	printf "%s\n" "$versiondate" > "$1/.versiondate" || \
	    err "can't write '$versiondate'" "update_xbmkver" "$@"; :
}

mkversion()
{
	printf "%s\nWebsite: %s\n" "$relname" "$projectsite"
}

xbmk_sanitize_version()
{
	[ -n "$version" ] && version="$(printf '%s\n' "$version" | sed \
		's/[[:space:]]//g; s/\.\.//g; s/\.\///g; s/\//-/g; s/^-//')" \
	&& [ -z "$version" ] && \
		err "'version' empty after sanitization" \
		    "xbmk_sanitize_version" "$@"; :
}

mktarball()
{
	printf "Creating tar archive '%s' from directory '%s'\n" "$2" "$1"

	[ "${2%/*}" != "$2" ] && \
		x_ mkdir -p "${2%/*}"

	x_ tar -c "$1" | xz -T$XBMK_THREADS -9e > "$2" || \
	    err "can't make tarball '$1'" "mktarball" "$@"
}

e()
{
	es_t="e"
	[ $# -gt 1 ] && \
		es_t="$2"

	es2="already exists"
	estr="[ -$es_t \"\$1\" ] || return 1"

	if [ $# -gt 2 ]; then
		estr="[ -$es_t \"\$1\" ] && return 1"
		es2="missing"
	fi

	eval "$estr"
	printf "%s %s\n" "$1" "$es2" 1>&2
}

mkimport_uboot()
{
	upstream="${1-}"
	upstream="${upstream##*/}"
	[ -z "$upstream" ] && upstream="default"

	arm64="rk3308 rk3328 rk3368 rk3399 rk3568 rk3566 rk3588 pine ARM64 \
	    mt7981 mt7986 mt7987 mt7988 mt8183 mt8365 mt8512 mt8516 mt8518"
	arm32="rk3288"

	x_ "$mk" -f u-boot "$upstream"

#	mk_uboot_configs X86 "i386-elf" # TODO distinguish amd64 startup

	mk_uboot_configs "$arm64" "aarch64-elf arm-eabi" "$upstream"
	mk_uboot_configs "$arm32" "arm-eabi" "$upstream"

#	mk_uboot_configs ARCH_RV64I "riscv64-elf" "$upstream"
}

mk_uboot_configs()
{
	x_ chkvar "$xbtmp" xbtmp

	ucfgs="src/u-boot/$3/configs"

	rm -f "$xbtmp/ucfg"
	for au in $1; do
		grep -Ri "${au}" "$ucfgs" | grep "=y" | \
		    awk -F ':' '{print $1}' >> "$xbtmp/ucfg" || :
	done
	for au in $1; do
		for af in "$ucfgs"/*"$au"*; do
			[ -f "$af" ] || continue; :
			printf "%s\n" "$af" >> "$xbtmp/ucfg" || \
			    err "can't make ucfg" "mkimport_uboot" "$@"; :
		done
	done

	while read -r af; do
		cp_uboot_cfg "$af" "$2"
	done < "$xbtmp/ucfg" || err "can't read ucfg" mkimport_uboot "$@";
}

cp_uboot_cfg()
{
	udir="${1##*/}"
	udir="$(printf "%s\n" "$udir" | sed 's,-,_,g')"

	x_ chkvar "$udir" udir

	ldir="config/module/u-boot/uboot_$udir"

	x_ remkdir "$ldir" "$ldir/config"
	x_ cp "$1" "$ldir/config/default"

	x_ printf "tree=\"default\"\n" > "$ldir/target.cfg" || \
	    err "can't make target.cfg tree=" cp_uboot_config "$@"
	x_ printf "xarch=\"%s\"\n" "$2" >> \
	    "$ldir/target.cfg" || err "targetfcg xarch" cp_uboot_config "$@";
	x_ printf "cpbin=\"y\"\n" >> \
	    "$ldir/target.cfg" || err "targetfcg cpbin" cp_uboot_config "$@";
	x_ printf "release=\"n\"" >> "$ldir/target.cfg" || \
	    err "can't set release=n" cp_uboot_config "$@"; :
}

pad_one_byte()
{
	paddedfile="$(mktemp || err "mktemp pad_one_byte")" || \
	    err "can't make tmp file" "pad_one_byte" "$@"

	x_ cat "$1" "config/snippet/0" > "$paddedfile" || \
	    err "could not pad file '$paddedfile'" "pad_one_byte" "$1"; :

	x_ mv "$paddedfile" "$1"
}

unpad_one_byte()
{
	xromsize="$(expr $(stat -c '%s' "$1") - 1)" || \
	    err "can't increment file size" "unpad_one_byte" "$@"

	[ $xromsize -lt 524288 ] && \
		err "too small, $xromsize: $1" "unpad_one_byte" "$@"

	unpaddedfile="$(mktemp || err "mktemp unpad_one_byte")" || \
	    err "can't make tmp file" "unpad_one_byte" "$@"

	x_ dd if="$1" of="$unpaddedfile" bs=$xromsize count=1
	x_ mv "$unpaddedfile" "$1"
}

remkdir()
{
	x_ rm -Rf "$@"
	x_ mkdir -p "$@"
}

fx_()
{
	xchk fx_ "$@"
	xcmd="$1"

	xfile="$(mktemp || err "can't create tmpfile")" || \
	    err "can't make tmpfile" "fx_" "$@"

	x_ rm -f "$xfile"
	x_ touch "$xfile"

	shift 1

	"$@" 2>/dev/null | sort 1>"$xfile" 2>/dev/null || \
	    err "can't sort to '$xfile'" "fx_" "$xcmd" "$@"

	dx_ "$xcmd" "$xfile" || :
	x_ rm -f "$xfile"
}

dx_()
{
	xchk dx_ "$@"

	[ ! -f "$2" ] && return 0

	while read -r fx; do
		$1 "$fx" || return 1; :
	done < "$2" || err "cannot read '$2'" "dx_" "$@"; :
}

xchk()
{
	if [ $# -lt 3 ]; then
		err "$1 needs at least two arguments" "xchk" "$@"
	elif [ -z "$2" ] || [ -z "$3" ]; then
		err "arguments must not be empty" "xchk" "$@"
	fi
}

# Print human-friendly list of supported chromebooks,
# in Markdown format, for inclusion in the Libreboot Support List
#
# <nic-Pi> The human readable names for Chromebooks only show up in the Kconfig help texts: https://elixir.bootlin.com/coreboot/26.03/source/src/mainboard/google/brya/Kconfig.name#L20
# <leah> that's fine nic-Pi 
# <leah> i am a master with grep and awk
# <leah> the best, in fact. i am grep and awk black belt champion
# <leah> right after i go to my local shop to buy tea and sugar. and milk
#
mkcros_info()
{
	( x_ "$mk" -f coreboot chromebook 1>/dev/null 2>/dev/null ) || return 0

	sedr="board supports the following devices,codename includes"

	for i in `find src/coreboot/default/src/mainboard/google/ -type f \
	    -name "Kconfig.name" | sort`; do
		grep -v config\ BOARD_ $i | \
		    grep -v SPDX | \
		    sed -e 's,",,g' | \
		    sed -e 's,comment ,#### Google ,g' | \
		    sed -e 's,\t  ,,g' | \
		    sed -e 's,\t,,g' | \
		    sed -e 's,See help text),see list below):,g' | \
		    sed -e 's,see help text for details),see list below),g' | \
		    sed -e 's,help,,g' | \
		    sed -e 's,bool ->  ,* ,g' | \
		    sed -e ':a' -e 'N' -e '$!ba' -e 's/\n\*/\*/g' | \
		    sed -e ':a' -e 'N' -e '$!ba' \
			-e 's/)\n\*/)\n\nCodenames:\n\n\*/g' | \
		    sed -e ':a' -e 'N' -e '$!ba' \
			-e 's/ devices:\n-/ devices:\n\n-/g' | \
		    sed -e "s,$sedr,g"; :
	done

	# I got sick of having completely opaque board names in lbmk.
	# This list can go in the docs, corresponding to codenames.
	:
}
