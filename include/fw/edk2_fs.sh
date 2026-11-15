# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2026 Leah Rowe <leah@libreboot.org>

# Build filesystem drivers for EDK2, from source.

# We do not use MrChromebox EDK2's bundled filesystem drivers.
# We build our own, to have complete control over the source code.
# MrChromebox bundles them pre-compiled, with source code revisions
# specified, but we still can't know reliably which EDK2 tree was
# used or how exactly they were compiled. These drivers are built
# using Pete Batard's modifications of GRUB and ntfs-3g drivers.

# MrChromebox also uses these sources. The build logic in this
# file is an analog of what MrChromebox likely did for his builds.

# Check files in:
# config/module/edk2_fs_drivers
# config/submodule/edk2_fs_drivers
# config/data/edk2_fs_drivers

# We replace FS driver builds in MrChromeBox EDK2, at:
# FSDrivers/
# See: modifications to coreboot edk2 Makefiles

# An mkhelper runs build_edk2_fs_drivers and we place Pete's
# code into EDK2 as submodules. We then use the builds in EDK2,
# replacing MrChromebox's own builds inside his EDK2 payload.
# This allows us to add whatever drivers we want in builds.

# Please note: expected to build on an x86_64 host (gcc-linux).
# Multilib toolchain required for IA32 driver builds.

# mkhelper for: config/module/edk2_fs_drivers
build_edk2_fs_drivers()
{
(
	# EDK2 edk2setup.sh needs GNU BASH
	bash_path=""

	x_ command -v bash > "$xbtmp/bash" || \
	    err "Can't get bash path" get_bash_path "$@"; :
	read -r bash_path < "$xbtmp/bash" || \
	    err "Can't read bash path" build_edk2_fs_drivers "$@"

	x_ chkvar "$xbtmp" xbtmp
	rm -Rf "$xbtmp/edk2_fs_drivers"
	cp -a "$srcdir" "$xbtmp/edk2_fs_drivers"

	x_ chkvar "$xbmkpwd" xbmkpwd
	x_ make -C "$xbtmp/edk2_fs_drivers/BaseTools"

	export EDK2_PATH="$xbtmp/edk2_fs_drivers"
	export EDK_TOOLS_PATH="$EDK2_PATH/BaseTools"
	export CONF_PATH="$EDK2_PATH/Conf"
	export PYTHON_COMMAND="$python"

	x_ build_edk2_fs_drivers_efifspkg "$bash_path"
	x_ build_edk2_fs_drivers_ntfs_3g "$bash_path"

	x_ copy_edk2_fs_drivers

) || \
	err "Could not build FS drivers" build_edk2_fs_drivers "$@"; :
}

# Build Pete Batard's modified EfiFsPkg for EFI
#
build_edk2_fs_drivers_efifspkg()
{
(
	export SHELL="$1"

	x_ chkvar "$xbmkpwd" xbmkpwd
	x_ cd "$xbtmp/edk2_fs_drivers"

	export WORKSPACE="$xbtmp/edk2_fs_drivers"
	export PACKAGES_PATH="$WORKSPACE:$EDK2_PATH"

	source "edksetup.sh" --reconfig || \
	    err "edksetup.sh" build_edk2_fs_drivers_efifspkg "$@"; :

	for earch in "IA32" "X64"; do

		x_ "./EfiFsPkg/set_grub_cpu.sh" $earch

		x_ build -a $earch -b RELEASE -t GCC -p EfiFsPkg/EfiFsPkg.dsc
	done
) || \
	err "Could not build EfiFsPkg" build_edk2_fs_drivers_efifspkg "$@"; :
}

# Build Pete Batard's modified ntfs-3g for EFI
#
build_edk2_fs_drivers_ntfs_3g()
{
(
	x_ chkvar "$xbmkpwd" xbmkpwd

	export SHELL="$1"

	export WORKSPACE="$xbtmp/edk2_fs_drivers/ntfs-3g"
	x_ cd "$WORKSPACE"

	export EDK2_PATH="$xbtmp/edk2_fs_drivers"
	export PACKAGES_PATH="$WORKSPACE:$EDK2_PATH"

	source "$EDK2_PATH/edksetup.sh" --reconfig || \
	    err "edksetup.sh" build_edk2_fs_drivers_ntfs_3g "$@"; :

	for earch in "IA32" "X64"; do
		x_ build -a $earch -b RELEASE -t GCC -p uefi-driver.dsc
	done
) || \
	err "Could not build ntfs-3g" build_edk2_fs_drivers_ntfs_3g "$@"; :
}

# Move and rename builds for xbmk build.list
copy_edk2_fs_drivers()
{
(
	x_ chkvar "$xbmkpwd" xbmkpwd
	x_ cd "$xbtmp/edk2_fs_drivers"

	x_ remkdir "xbuild"
	x_ remkdir "xbuild/EfiFsPkg" "xbuild/ntfs-3g"

	for xcopy in "IA32" "X64"; do
		esuffix="ia32"
		[ "$xcopy" = "X64" ] && \
			esuffix="x64"

		x_ copy_edk2_fs_driver_project \
		    "Build/EfiFs/RELEASE_GCC/$xcopy" "xbuild/EfiFsPkg"

		x_ copy_edk2_fs_driver_project \
		    "ntfs-3g/Build/RELEASE_GCC/$xcopy" "xbuild/ntfs-3g"

	done

	x_ rm -Rf "$xbmkpwd/$srcdir/xbuild"
	mv "xbuild" "$xbmkpwd/$srcdir/xbuild"
) || \
	err "Could not copy edk2 fs drivers" copy_edk2_fs_drivers "$@"; :
}

copy_edk2_fs_driver_project()
{
	ebuilddir="$1"
	etargetdir="$2"

	x_ chkvar "$ebuilddir" ebuilddir
	x_ chkvar "$etargetdir" etargetdir

	for xbuild in "$ebuilddir/"*.efi; do
		[ -f "$xbuild" ] || continue; :

		tbuild="${xbuild%.efi}_$esuffix.efi"
		tbuild="$etargetdir/${tbuild##*/}"

		x_ cp "$xbuild" "$tbuild"
	done
}











