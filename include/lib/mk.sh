# SPDX-License-Identifier: GPL-3.0-only

# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>
# Copyright (c) 2020-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2025 Alper Nebi Yasak <alpernebiyasak@gmail.com>

# General library of functionality used by the rest of the build system
#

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

	# tar and xz are run separately, each error-checked, because
	# a pipeline's exit status is that of the last command; xz
	# would otherwise mask a tar failure, yielding a corrupt tarball
	#
	xtardir="${2%/*}"
	[ "$xtardir" = "$2" ] && xtardir="."

	xtar="$(mktemp "$xtardir/tarball.XXXXXX" || \
	    err "mktemp mktarball")" || \
	    err "can't make tmpfile" "mktarball" "$@"

	x_ tar -c "$1" -f "$xtar" || \
	    err "can't make tar archive '$1'" "mktarball" "$@"

	x_ xz -T$XBMK_THREADS -9e -c "$xtar" > "$2" || \
	    err "can't compress tarball '$2'" "mktarball" "$@"

	x_ rm -f "$xtar"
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

	# producer stderr must not be discarded, and pipefail must be
	# used, because sort's exit status would otherwise hide a
	# producer failure, causing dx_ to process a partial list
	#
	set -o pipefail
	"$@" | sort 1>"$xfile" 2>/dev/null || \
	    err "can't sort to '$xfile'" "fx_" "$xcmd" "$@"
	set +o pipefail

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
