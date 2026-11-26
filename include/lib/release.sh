# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2023-2026 Leah Rowe <leah@libreboot.org>

# This file contains logic for building full releases, coordinating
# all other logic from the rest of the best system. Shim logic here.

# Usage (src and roms): ./mk release
# To get just src: ./mk release src
#

reldest=""
reldir=""
rsrc=""
vdir=""
mktest=""

mktest()
{
	mktest="y"
	x_ mkrelease "$@"
}

mkrelease()
{
	release_args="src tarball bin"
	[ "${1-}" = "src" ] && \
		release_args="src tarball" # don't build binary tarballs

	unset XBMK_RELEASE
	[ "$mktest" != "y" ] && \
		export XBMK_RELEASE="y"

	reldir="release"
	reldest="$reldir/$version"
	[ -e "$reldest" ] && \
		err "already exists: \"$reldest\"" "release" "$@"

	vdir="$(mktemp -d || err "can't make vdir")" || \
	    err "can't make tmp vdir" "release" "$@"

	x_ chkvar "$vdir" vdir

	vdir="$vdir/$version"
	rsrc="$vdir/${relname}_src"

	remkdir "$vdir"
	x_ git clone . "$rsrc"
	update_xbmkver "$rsrc"

	if [ "$mktest" = "y" ]; then # ./mk test
		x_ prep_release test
	else # ./mk release
		for relcmd in $release_args; do
			x_ prep_release $relcmd
		done
	fi

	x_ rm -Rf "$rsrc"

	x_ mkdir -p "$reldir"
	x_ mv "$vdir" "$reldir"
	x_ rm -Rf "${vdir%"/$version"}"

	printf "\n\nDONE! Check release files under %s\n" "$reldest"
}

prep_release()
{
	(
	if [ "$1" != "tarball" ]; then
		x_ cd "$rsrc"
		[ ! -e "cache" ] && \
			x_ ln -s "$xbmkcache" "cache"; :
	fi

	prep_release_$1

	) || err "can't prep release $1" "prep_release" "$@"
}

prep_release_src()
{
	x_ cp -R "util/sbase" "util/sbase2"
	x_ ./mk -f

	fx_ "x_ rm -Rf" x_ find . -name ".git"
	fx_ "x_ rm -Rf" x_ find . -name ".gitmodules"

	( fx_ nuke_rsrc x_ find config/module -type f -name "nuke.list" ) || \
	    err "can't prune project files" "prep_release_src" "$@"; :
}

nuke_rsrc()
{
	x_ chkvar "$rsrc" rsrc
	x_ chkvar "${1-}" "nuke_rsrc arg1"

	nuke "$rsrc" "$1"
}

nuke()
{
	x_ chkvar "${1-}" "nuke arg1"
	x_ chkvar "${2-}" "nuke arg2"

	r="$1/src/${2#config/module/}"

	if [ -d "${r%/*}" ]; then
		x_ cd "${r%/*}"
		dx_ "x_ rm -Rf" "$1/$2"
	fi
}

prep_release_tarball()
{
	x_ chkvar "$rsrc" rsrc

	git log --graph --pretty=format:'%Cred%h%Creset %s %Creset' \
	    --abbrev-commit > "$rsrc/CHANGELOG" || \
	    err "can't create '$rsrc/CHANGELOG'" "prep_release_tarball" "$@" 

	x_ rm -f "$rsrc/lock" "$rsrc/cache"
	x_ rm -Rf "$rsrc/xbmkwd" "$rsrc/util/sbase"
	x_ mv "$rsrc/util/sbase2" "$rsrc/util/sbase";

	(
	x_ cd "${rsrc%/*}"
	x_ mktarball "${rsrc##*/}" "${rsrc##*/}.tar.xz"

	) || err "can't create src tarball" "prep_release_tarball" "$@"; :
}

prep_release_bin()
{
	x_ ./mk -d coreboot

	for bincmd in coreboot pico-serprog stm32-vserprog pcsx-redux; do
		x_ ./mk -b $bincmd
	done

	x_ mv bin ../roms
}

prep_release_test()
{
	# when we want to test other parts of lbmk, we may not
	# want to test coreboot roms. we want to test other projects.

	# this is an exhaustive test, but tests coreboot last, which
	# is the most time-consuming part. we often want to test that
	# earlier parts don't fail first.

	progs="biosutilities deguard docs flashprog int libarchive \
	    me_cleaner mxmdump pcsx-redux pico-sdk pico-serprog \
	    seabios stm32-vserprog u-boot uefitool coreboot"

	for ptest in $progs; do
		for ftest in d f b; do
			x_ ./mk -$ftest "$ptest"
		done
	done

	for ptest in $progs; do
		for ftest in s l u; do
			yes '' | ./mk -$ftest "$ptest" || \
			    err "TEST FAIL: ./mk -$ftest '$ptest'";
		done
	done
}
