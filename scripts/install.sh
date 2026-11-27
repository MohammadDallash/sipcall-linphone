#!/bin/zsh
# Install sipcall plus the patched baresip pieces into ~/.local.
#
#   scripts/install.sh          macOS: use ./build/out if present, otherwise ./prebuilt
#                               Linux: use ./build/out (run scripts/build.sh first)
set -euo pipefail

ROOT="${0:A:h:h}"
BIN="$HOME/.local/bin"

if [[ "$OSTYPE" == darwin* ]]; then
	SRC="$ROOT/build/out"
	[[ -d "$SRC/lib" ]] || SRC="$ROOT/prebuilt"

	LIB="$HOME/.local/lib/baresip-patched"
	MODS="$HOME/.local/lib/baresip-modules"
	BREW_MODS="$(brew --prefix baresip)/lib/baresip/modules"

	[[ -d "$BREW_MODS" ]] || { echo "install.sh: brew install baresip first" >&2; exit 1; }
	echo "== installing from $SRC"

	mkdir -p "$LIB" "$MODS" "$BIN"
	cp -P "$SRC"/lib/*.dylib "$LIB/"

	# Homebrew's modules, with the self-built opus.so and the patched ice.so in place of its own.
	for m in "$BREW_MODS"/*.so; do
		ln -sf "$m" "$MODS/"
	done
	rm -f "$MODS/opus.so" "$MODS/ice.so"
	cp "$SRC"/modules/opus.so "$SRC"/modules/ice.so "$MODS/"
	installed=("$LIB" "$MODS")
	baresip=(env DYLD_LIBRARY_PATH="$LIB" baresip)
else
	SRC="$ROOT/build/out/baresip"
	PREFIX="${LINUX_PREFIX:-$HOME/.local/opt/baresip}"
	[[ -x "$SRC/bin/baresip" ]] || { echo "install.sh: run scripts/build.sh first" >&2; exit 1; }
	echo "== installing from $SRC"

	rm -rf "$PREFIX"
	mkdir -p "${PREFIX:h}" "$BIN"
	cp -a "$SRC" "$PREFIX"
	installed=("$PREFIX")
	baresip=("$PREFIX/bin/baresip")
fi

install -m 755 "$ROOT/bin/sipcall" "$BIN/sipcall"

# baresip writes a default ~/.baresip/config on its first run; sipcall starts from that.
if [[ ! -e "$HOME/.baresip/config" ]]; then
	echo "== creating ~/.baresip/config"
	had_accounts=0; [[ -e "$HOME/.baresip/accounts" ]] && had_accounts=1
	"${baresip[@]}" -f "$HOME/.baresip" -t 1 < /dev/null > /dev/null 2>&1 || true
	# Drop the template accounts file it writes: sipcall takes the password from the keyring.
	(( had_accounts )) || rm -f "$HOME/.baresip/accounts"
fi

echo "== installed:"
echo "   $BIN/sipcall"
printf '   %s\n' "${installed[@]}"
[[ ":$PATH:" == *":$BIN:"* ]] || echo "note: add $BIN to PATH, e.g. in ~/.zprofile"
