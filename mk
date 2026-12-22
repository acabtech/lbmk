#!/usr/bin/env bash

# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2020-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2022 Caleb La Grange <thonkpeasant@protonmail.com>
# Copyright (c) 2022-2023 Alper Nebi Yasak <alpernebiyasak@gmail.com>
# Copyright (c) 2022 Ferass El Hafidi <vitali64pmemail@protonmail.com>

# shebang set back to bash (previously sh) because edksetup.sh needs it.
# in practise, most of the build system still mostly only uses POSIX features.

# Source-based package manager for building firmware images and releases.
# Generalised logic with support for Kconfig, Autoconf and CMake build
# systems; specific projects define plugin logic via "mkhelpers" which
# define functions to execute pre-config, pre-make, post-make and so on.
# It is similar conceptually to what you'd find in a BSD ports system.

# All projects are built using this file. It builds absolutely everything.
# This logic implements what is essentially a source-based package manager,
# analogous to something like Gentoo's portage build system, or BSD ports.
#

set -u -e

export LC_ALL="C.UTF-8"

export LANG="C.UTF-8"
export LANGUAGE="C.UTF-8"
export LC_CTYPE="C.UTF-8"
export LC_NUMERIC="C.UTF-8"
export LC_TIME="C.UTF-8"
export LC_COLLATE="C.UTF-8"
export LC_MONETARY="C.UTF-8"
export LC_MESSAGES="C.UTF-8"
export LC_PAPER="C.UTF-8"
export LC_NAME="C.UTF-8"
export LC_ADDRESS="C.UTF-8"
export LC_TELEPHONE="C.UTF-8"
export LC_MEASUREMENT="C.UTF-8"
export LC_IDENTIFICATION="C.UTF-8"

findpath()
{
	while [ $# -gt 0 ]; do
		readlink -f "$1" 2>/dev/null || \
		    x_ realpath "$1" 2>/dev/null; :
		shift 1
	done
}

chkvar()
{
	[ -z "${1-}" ] && \
	    err "!!ABORT TRAP: empty path prefix '${2-}'; DIRECTORY ESCAPE!!"; :
}

x_()
{
	[ $# -lt 1 ] || "$@" || err "UNHANDLED ERROR" "x_" "$@"; :
}

err()
{
	printf '%s\n' "$@" | awk '{printf "\"%s\" ", $0}' 1>&2
	printf "ERROR!\n" 1>&2

	exit 1
}

(
mk="$0"
[ "${mk##*/}" != "$mk" ] || \
    mk="$(x_ command -v "$mk")" || exit 1

mk="$(x_ findpath "$mk")" || exit 1
xbmkpwd="$(x_ dirname "$mk")" || exit 1

x_ chkvar "$xbmkpwd" xbmkpwd
xbmkcache="$xbmkpwd/cache"

x_ cd "$xbmkpwd"

. "include/lib/mk.sh"
. "include/env/init.sh"
x_ xbmk_init "$@"

. "include/env/get.sh"

. "include/fw/inject/vendor.sh"
. "include/fw/inject/vendor_mrc.sh"
. "include/fw/inject/inject.sh"
. "include/fw/rom/serprog.sh"
. "include/fw/rom/coreboot.sh"
. "include/fw/edk2/fs.sh"

. "include/lib/release.sh"

_f="${1-}"
shift 1 2>/dev/null || :

for xmkarg in version test release download inject cros_info; do
	[ "$_f" = "$xmkarg" ] || continue;
	x_ mk$xmkarg "$@"
	exit 0
done

# macros, overridden depending on the flag
if_make_config=":"
if_build=":" # can be false even if make is true
if_dry_build=":"
if_not_make_config=""
if_not_build=""
if_not_dry_build=""
if_not_fetch=""
if_skip_build=":"

# per-project, per-target variables reinitialised per-target
cfgvars="autogenargs cmakedir configureargs badhash badtghash bootstrapargs \
    build_depend cleanargs fetch_depend makeargs mkhelper noconfig postmake \
    premake release rev tree xarch xgcctree xlang cfgname \
    if_not_skip_build cook_config seen preconfig cpbin target_translate"

eval "$(newvar $cfgvars)" # initialise them here as well

buildcfg=""
defscan=""
dest_dir=""
flag=""
forcepull=""
listfile=""
mdir=""
mkhelpercfg=""
mode=""
project=""
srcdir=""
target=""
target_dir=""
_tcfg=""

# when saved to e.g. coreboot src. can be overridden by projects
cfgname_default=".config" # e.g. src/coreboot/default/.config

# label for dx_ (via fx_) when no project is given: run the current
# flag against every module. the command label must not embed "$mk",
# because dx_ word-splits it, so use a function instead.
xmk_runall()
{
	x_ "$mk" "$flag" "$1"
}

main()
{
	flags="f:F:b:m:u:s:l:n:d:"

	while getopts $flags option
	do
		[ -n "$flag" ] && \
			err "only one flag is permitted" "trees" "$@"

		flag="$1"

		# the "mode" variable is affixed to a make command, example:
		# "$mk" -m coreboot does: make menuconfig -C src/coreboot/tree

		case "$flag" in
		-b) : ;; # build a source tree
		-d) # dry builds. -d is like -b but skips many build steps
			if_dry_build=""
			if_not_dry_build=":"
			;;
		-f|-F) # download source code for a project
			if_not_fetch=":"
			if_dry_build=""
			if_not_dry_build=":"
			[ "$flag" = "-F" ] && \
				forcepull="y"; : # never skip git fetch/pull
			;;
		-u) mode="oldconfig" ;;
		-m) mode="menuconfig" ;;
		-s) mode="savedefconfig" ;;
		-l) mode="olddefconfig" ;;
		-n) mode="nconfig" ;;
		*) err "invalid option '-$option'" "trees" "$@" ;;
		esac

		if [ -z "$mode" ]; then
			if_build=""
			if_not_build=":"
		fi
		if [ "${mode%config}" != "$mode" ]; then
			if_make_config=""
			if_not_make_config=":"
		fi

		if [ -z "${OPTARG+x}" ]; then
			shift 1
			break
		fi

		# user can type e.g. ./mk -f src/flashprog
		project="${OPTARG#src/}"
		project="${project#config/module/}"

		shift 2
	done

	[ -z "$flag" ] && err "missing flag ($flags)" "trees" "$@"
	[ -z "$project" ] && \
		x_ fx_ xmk_runall x_ find "config/module" \
		    -mindepth 1 -maxdepth 1 -type d && return 0
	[ ! -d "config/module/$project" ] && \
		err "module '$project' not found" main "$flag" "" "$@"

	datadir="config/data/$project"
	configdir="config/module/$project"
	[ "${1-}" = "list" ] && \
		x_ ls -1 "$configdir" && \
		return 0

	x_ chkvar "$datadir" datadir
	listfile="$datadir/build.list"
	[ ! -f "$listfile" ] && \
		listfile="" # TODO: override listfile per-tree

	mkhelpercfg="$datadir/mkhelper.cfg"

	x_ chkvar "$xbtmp" xbtmp
	e "$mkhelpercfg" f missing && \
		mkhelpercfg="$xbtmp/mkhelper.cfg"

	x_ touch "$mkhelpercfg"

	# do not remkdir "${tmpgit%/*}"; that would wipe $xbtmp, deleting
	# the python shim in $xbtmp/xbmkpath, which child instances (which
	# skip initialisation) rely on via PATH. only ensure it exists:
	x_ mkdir -p "${tmpgit%/*}"
	x_ touch "$mkhelpercfg"

	[ ! -d "$configdir" ] && err "missing '$configdir'" handle_target "$@"


	if [ $# -lt 1 ]; then
		x_ chkvar "$configdir" configdir
		for tgcfg in "$configdir"/*; do
			[ -d "$tgcfg" ] || continue; :
			x_ "$mk" $flag $project $tgcfg
		done
		return 0
	fi

	while [ $# -gt 0 ]; do
		handle_target "$1"
		shift 1
	done
}

handle_target()
{
	unset CROSS_COMPILE
	export PATH="$xbmkpath"

	printf "'make %s', '%s', '%s'\n" "$mode" "$project" "$1"

	target="${1##*/}"
	target_dir="$configdir/$target"
	defscan="$target_dir/config"

	x_ chkvar "$target" target
	x_ chkvar "$target_dir" target_dir
	x_ chkvar "$configdir" configdir

	configure_target "$target_dir" && \
		$if_not_fetch x_ handle_buildcfg

	$if_build $if_not_fetch \
		x_ $postmake; :
}

configure_target()
{
	x_ chkvar "$1" "configure_target arg1"

	_tcfg="$1/target.cfg"

	eval "$(newvar $cfgvars)"

	. "$mkhelpercfg" # mkhelper reinitialisation

	x_ try_target_translate "$@"

	# override target/tree specific variables from per-target config:
	while [ -z "$rev" ] && try_target_config; do :; done
	[ -z "$tree" ] && \
		err "$project/$target: tree unset" configure_target "$@"

	srcdir="src/$project/$tree"

	x_ chkvar "$xbtmp" xbtmp
	x_ chkvar "$target_dir" target_dir

	# specify directory containing e.g. coreboot defconfigs
	x_ mkdir -p "$xbtmp/noconfig/config"
	x_ touch "$xbtmp/noconfig/config/noconfig"
	[ "$noconfig" = "y" ] && \
		defscan="$xbtmp/noconfig/config" # no configs on this project
	( fx_ "eval exit 1 && err" find "$target_dir/config" -type f ) || \
		[ -n "$defscan" ] || defscan="$target_dir/config"

	# filename in srcdir when copying e.g. coreboot defconfig -> .config
	[ -z "$cfgname" ] && cfgname="$cfgname_default" # e.g. $srcdir/.config

	# if noconfig isn't set, there needs to be a config dir in xbmk.
	# coreboot needs a .config or it will behave unpredictably. we will
	# use the do_build macro to disable builds in this situation. this
	# does not disable mkhelpers or dry builds.
	if [ ! -d "$target_dir/config" ] && [ "$noconfig" != "y" ]; then
		if_not_skip_build=":" # skip make on e.g. ./mk -b coreboot default
		if_skip_build=""
	fi

	[ "$XBMK_RELEASE" = "y" ] && [ "$release" = "n" ] && \
		return 1

	x_ chkvar "$xbmkpwd" xbmkpwd
	mdir="$xbmkpwd/config/submodule/$project/$tree"

	if [ ! -f "CHANGELOG" ]; then
		mk_dependencies -f $fetch_depend $build_depend

		delete_old_project_files
		x_ fetch_trees
	fi

	$if_build $if_not_dry_build $if_not_fetch \
		mk_dependencies -b $build_depend; :
}

# e.g. coreboot/x220_8mb -> coreboot/lenovo_thinkpad_x220_8mb
try_target_translate()
{
	[ -z "$target_translate" ] && \
		return 0; :

	[ -d "${_tcfg%/*}" ] && \
		return 0; :

	_tst="$(x_ $target_translate "$target")" || \
	    err "can't translate '$target'" configure_target "$@"; :

	[ ! -d "$_tst" ] && \
		return 0; :

	printf "Old target '%s/%s' translated to '%s/%s'\n" \
	    "$project" "$target" "$project" "${_tst##*/}"

	target="${_tst##*/}"
	_tcfg="${_tst}/target.cfg"
	target_dir="$configdir/$target"
	defscan="$target_dir/config"
}

try_target_config()
{
	printf "Try %s/%s config: %s\n" "$project" "$_tcfg" "$target"

	rev=""
	tree=""

	. "$_tcfg" || err "Can't read '$_tcfg'" configure_target "$@"

	_tname="${_tcfg%/*}"
	_tname="${_tname##*/}"

	for loopvar in $seen; do
		[ "$loopvar" = "$_tname" ] && \
			err "$project/$target: infinite tree loop"
	done

	seen="$seen $_tname"

	if [ -n "$rev" ] && [ -z "$tree" ]; then
		# this makes setting tree= optional on configless projects
		tree="${_tcfg%/target.cfg}"
		tree="${tree##*/}"
	elif [ -z "$tree" ]; then
		err "$project/$target: tree unset" try_target_config "$@"
	fi

	[ "${_tcfg%/*/target.cfg}" = "${_tcfg%"/$tree/target.cfg"}" ] && \
		return 1 # target and tree matching was successful

	_ncfg="${_tcfg%/*/target.cfg}/$tree/target.cfg"
	[ "$_ncfg" = "$_tcfg" ] && \
		err "$project/$target: can't determine tree" "$@" # no change

	_tcfg="$_ncfg" # try next
}

# projects can specify which other projects
# to build first, as declared dependencies:
mk_dependencies()
{
	bdf="${1-}"
	shift 1 2>/dev/null || :
	while [ $# -gt 0 ]; do
		bd_tree="${1##*/}"
		[ "${1%%/*}" = "$1" ] && bd_tree="" # build all trees

		[ -z "${1%%/*}" ] && \
			err "$project/$tree: !bd '$1'" mk_dependencies "$@"

		x_ "$mk" $bdf ${1%%/*} $bd_tree; :
		shift 1
	done; :
}

handle_buildcfg()
{
	$if_build \
		x_ $preconfig # for e.g. ./mk -d coreboot default (build utils)

	[ -z "$defscan" ] && err "defscan empty" handle_buildcfg "$@"

	[ ! -d "$srcdir" ] || for y in "$defscan"/*
	do
		[ -f "$y" ] || continue

		buildcfg="$y"
		dest_dir="elf/$project/$tree/$target/${y##*/}"

		$if_build $if_not_dry_build \
			check_build_environment "$y" || continue

		$if_build \
			x_ $premake

		$if_not_skip_build \
			handle_makefile # also supports non-build operations

		$if_build \
			x_ $mkhelper; :

		$if_build $if_not_dry_build $if_not_skip_build \
			copy_elf; :
	done; :
}

check_build_environment()
{
	elf_rval=0

	[ ! -f "$1" ] && return 1

	x_ chkvar "$dest_dir" dest_dir
	( fx_ "eval exit 1 && err" find "$dest_dir" -type f ) || elf_rval=1; :

	if [ $elf_rval -gt 0 ]; then
		copy_elf_bin
		return 1
	fi

	for xgccarg in $xarch; do
		check_xgcc "$xgccarg"
	done
}

# build coreboot crossgcc, for coreboot and u-boot builds
#
check_xgcc()
{
	cbdir="src/coreboot/$tree"

	[ "$project" != "coreboot" ] && \
		cbdir="src/coreboot/default"
	[ -n "$xgcctree" ] && \
		cbdir="src/coreboot/$xgcctree"

	cbelfdir="elf${cbdir#src}"

	xfix="${1%-*}"
	[ "$xfix" = "x86_64" ] && xfix="x64"
	[ "$xfix" = "riscv64" ] && xfix="riscv"

	x_ chkvar "$cbelfdir" cbelfdir
	xgccfile="$cbelfdir/xgcc_${xfix}_was_compiled"
	xgccargs="crossgcc-$xfix UPDATED_SUBMODULES=1 CPUS=$XBMK_THREADS"

	x_ "$mk" -f coreboot "${cbdir#src/coreboot/}"
	x_ mkdir -p "$cbelfdir"

	x_ chkvar "$xbmkpwd" xbmkpwd
	x_ chkvar "$cbdir" cbdir

	# tell build systems what cross-compiler to use
	export PATH="$xbmkpwd/$cbdir/util/crossgcc/xgcc/bin:$PATH"
	export CROSS_COMPILE="${xarch% *}-"

	# coreboot-specific (we disable gnat on some trees)
	[ -n "$xlang" ] && \
		export BUILD_LANGUAGES="$xlang"

	[ -f "$xgccfile" ] && return 0 # skip (build already exists)

	make -C "$cbdir" $xgccargs || x_ make -C "$cbdir" $xgccargs

	x_ touch "$xgccfile" # prevent unnecessary re-build operations
}

handle_makefile()
{
	clean_src

	x_ chkvar "$srcdir" srcdir
	x_ chkvar "$cfgname" cfgname
	x_ chkvar "$buildcfg" buildcfg

	[ -f "$buildcfg" ] && [ "$noconfig" != "y" ] && \
		x_ cp "$buildcfg" "$srcdir/$cfgname"

	$if_not_skip_build $if_not_dry_build \
		run_make_command

	_copy="$cfgname"
	[ "$mode" = "savedefconfig" ] && \
		_copy="defconfig"

	x_ chkvar "$srcdir" srcdir
	x_ chkvar "$_copy" _copy
	x_ chkvar "$buildcfg" buildcfg

	[ "$noconfig" != "y" ] && [ -f "$srcdir/$_copy" ] && \
	    $if_make_config $if_not_skip_build \
		x_ cp "$srcdir/$_copy" "$buildcfg"; :
}

clean_src()
{
	check_makefile "$srcdir" || return 0
	$if_dry_build return 0

	make -C "$srcdir" distclean $cleanargs || \
	    x_ make -C "$srcdir" clean $cleanargs
}

run_make_command()
{
	[ -z "$cmakedir" ] || \
		x_ cmake -B "$srcdir" "$srcdir/$cmakedir"
	$if_build \
		check_autoconf "$srcdir"

	$if_build \
		x_ $cook_config

	check_makefile "$srcdir" && \
	    x_ make -C "$srcdir" $mode -j$XBMK_THREADS $makeargs
}

check_autoconf()
{
	(
	x_ cd "$1"

	[ -f "bootstrap" ] && \
		x_ ./bootstrap $bootstrapargs
	[ -f "autogen.sh" ] && \
		x_ ./autogen.sh $autogenargs
	[ -f "configure" ] && \
		x_ ./configure $configureargs; :

	) || err "can't bootstrap project: $1" check_autoconf "$@"; :
}

check_makefile()
{
	x_ chkvar "${1-}" "check_makefile first arg" 

	[ ! -f "$1/Makefile" ] && [ ! -f "$1/makefile" ] && \
	    [ ! -f "$1/GNUmakefile" ] && return 1; :
}

copy_elf()
{
	x_ chkvar "$dest_dir" dest_dir
	x_ chkvar "$srcdir" srcdir
	x_ chkvar "$dest_dir" dest_dir

	[ -f "$listfile" ] && \
		x_ mkdir -p "$dest_dir"

	if [ -f "$listfile" ]; then
		while read -r f; do
			[ -e "$srcdir/$f" ] && \
				x_ cp -R "$srcdir/$f" "$dest_dir"; :

		done < "$listfile" || err \
		    "cannot read '$listfile'" "copy_elf" "$@"; :
	fi

	copy_elf_bin
}

copy_elf_bin()
{
	# some targets are copied automatically from elf/
	# e.g. u-boot targets (where u-boot does hw init)
	#
	[ "${cpbin-}" = "y" ] || \
		return 0; :

	dest_cpbin="${dest_dir%/*}"
	x_ mkdir -p "bin"

	# tar and xz are run separately, each error-checked, because
	# a pipeline's exit status is that of the last command; xz
	# would otherwise mask a tar failure, yielding a corrupt tarball
	#
	xtar="$(mktemp "bin/tarball.XXXXXX" || \
	    err "mktemp copy_elf_bin")" || \
	    err "can't make tmpfile" "copy_elf_bin" "$@"

	x_ tar -c "$dest_cpbin" -f "$xtar" || \
	    err "can't archive '$dest_cpbin'" "copy_elf_bin" "$@"

	x_ xz -9e -c "$xtar" > "bin/$relname-$project-${dest_cpbin##*/}.tar.xz" || \
	    err "can't copy '$dest_cpbin' to bin/" copy_elf "$@"

	x_ rm -f "$xtar"
}

x_ main "$_f" "$@"

) || exit 1; :
