#!/bin/zsh
# Build the patched libre + baresip.
#
#   scripts/build.sh            build into ./build/out
#   VERSION=4.12.0 scripts/build.sh
#
# macOS: only the patched libre + libbaresip and the opus/ice modules, for Homebrew's baresip.
#        VERSION must match `brew list --versions baresip libre`.
# Linux: a complete baresip (binary, libraries, all modules whose dependencies are installed),
#        since distributions ship older baresip versions. It is installed to $LINUX_PREFIX.
# The patches were made for 4.12.0.
set -euo pipefail

VERSION="${VERSION:-4.12.0}"
ROOT="${0:A:h:h}"
WORK="$ROOT/build"
OUT="$WORK/out"
# Where scripts/install.sh puts the Linux build; baked into baresip as its module path.
LINUX_PREFIX="${LINUX_PREFIX:-$HOME/.local/opt/baresip}"

if [[ "$OSTYPE" == darwin* ]]; then
	OPENSSL="$(brew --prefix openssl@4 2>/dev/null || brew --prefix openssl)"
	for dep in cmake opus pkg-config; do
		brew list --versions "$dep" >/dev/null || { echo "build.sh: brew install $dep" >&2; exit 1; }
	done
	jobs=8
else
	for tool in cmake pkg-config cc curl patch; do
		command -v "$tool" >/dev/null || {
			echo "build.sh: $tool is missing. On Debian/Ubuntu:" >&2
			echo "  sudo apt install build-essential cmake pkg-config curl patch libssl-dev zlib1g-dev libopus-dev libasound2-dev libpulse-dev" >&2
			exit 1
		}
	done
	for lib in openssl opus; do
		pkg-config --exists "$lib" || { echo "build.sh: $lib development files are missing (libssl-dev, libopus-dev)" >&2; exit 1; }
	done
	jobs="$(nproc)"
fi

mkdir -p "$WORK" "$OUT"
cd "$WORK"

fetch() { # name -> ./<name>-$VERSION, fresh copy with patches applied
	rm -rf "$1-$VERSION"
	curl -fsSL "https://github.com/baresip/$1/archive/refs/tags/v$VERSION.tar.gz" | tar xz
	local prefix="$2"
	for p in "$ROOT"/patches/"$prefix"-*.patch; do
		echo "== applying ${p:t}"
		patch -p1 -d "$1-$VERSION" < "$p"
	done
}

fetch re libre
fetch baresip baresip

if [[ "$OSTYPE" == darwin* ]]; then
	mkdir -p "$OUT/lib" "$OUT/modules"

	echo "== building libre"
	cmake -S "re-$VERSION" -B "re-$VERSION/build" -DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_PREFIX_PATH="$OPENSSL"
	cmake --build "re-$VERSION/build" -j$jobs --target re-shared

	echo "== building libbaresip + opus/ice modules"
	cmake -S "baresip-$VERSION" -B "baresip-$VERSION/build" -DCMAKE_BUILD_TYPE=Release \
		-DMODULES="opus;ice" \
		-DCMAKE_PREFIX_PATH="$(brew --prefix libre);$(brew --prefix opus);$OPENSSL"
	cmake --build "baresip-$VERSION/build" -j$jobs --target baresip opus ice

	cp -P "re-$VERSION"/build/libre*.dylib "$OUT/lib/"
	cp -P "baresip-$VERSION"/build/libbaresip*.dylib "$OUT/lib/"
	cp "baresip-$VERSION"/build/modules/opus/opus.so "baresip-$VERSION"/build/modules/ice/ice.so \
		"$OUT/modules/"

	echo "== done: $OUT"
	ls -la "$OUT/lib" "$OUT/modules"
else
	# Staged in build/out/baresip; the $ORIGIN rpath lets it run from wherever install.sh copies it.
	stage="$OUT/baresip"
	rm -rf "$stage"
	common=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_LIBDIR=lib
		-DCMAKE_INSTALL_RPATH='$ORIGIN/../lib' -DCMAKE_INSTALL_PREFIX="$stage")

	echo "== building libre"
	cmake -S "re-$VERSION" -B "re-$VERSION/build" "${common[@]}"
	cmake --build "re-$VERSION/build" -j$jobs
	cmake --install "re-$VERSION/build"

	echo "== building baresip"
	cmake -S "baresip-$VERSION" -B "baresip-$VERSION/build" "${common[@]}" \
		-DCMAKE_PREFIX_PATH="$stage" \
		-DMOD_PATH="$LINUX_PREFIX/lib/baresip/modules" \
		-DSHARE_PATH="$LINUX_PREFIX/share/baresip"
	cmake --build "baresip-$VERSION/build" -j$jobs
	cmake --install "baresip-$VERSION/build"

	for m in opus ice srtp aufile ctrl_tcp rtcpsummary; do
		[[ -e "$stage/lib/baresip/modules/$m.so" ]] || { echo "build.sh: module $m was not built" >&2; exit 1; }
	done
	echo "== done: $stage"
	ls "$stage/bin" "$stage/lib/baresip/modules"
fi
