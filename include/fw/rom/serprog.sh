# SPDX-License-Identifier: GPL-3.0-or-later

# Copyright (c) 2023-2026 Leah Rowe <leah@libreboot.org>
# Copyright (c) 2023-2024 Riku Viitanen <riku.viitanen@protonmail.com>

# Build serprog images: stm32-vserprog and pico-serprog. These are
# used to create cheap NOR flash programmers for image flashing.
#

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

