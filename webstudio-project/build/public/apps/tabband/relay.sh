#!/bin/sh
# TABband Relay installer for macOS.
#
#   curl -fsSL https://surc.online/apps/tabband/relay.sh | sh
#
# What it does (no sudo, nothing outside your home folder):
#   1. checks this is a Mac (macOS 13 or newer) and which CPU (Apple silicon or Intel)
#   2. finds the latest release of https://github.com/zunovia/tabband-relay
#   3. downloads the macOS zip and SHA256SUMS.txt (https only) and checks the SHA-256
#   4. puts the program in ~/Applications/TABband Relay/
#   5. makes "TABband Relay.command" (double-click) and a link ~/.local/bin/tabband-relay
#   6. starts it in the "app" form (the setup page opens in your browser)
# If anything does not match, it stops before it installs anything.
#
# Run it again to update. Options are environment variables for "sh" (not for curl):
#   curl -fsSL https://surc.online/apps/tabband/relay.sh | TABBAND_RELAY_VERSION=0.2.0 sh
#     TABBAND_RELAY_VERSION=0.2.0   install this version instead of the latest
#     TABBAND_RELAY_NO_START=1      install only, do not start
#
# Written for the tools that come with macOS (/bin/sh is bash 3.2 there; BSD tools).

set -eu

REPO="zunovia/tabband-relay"
GH="https://github.com"
APP_DIR_NAME="TABband Relay"
BIN_NAME="tabband-relay"

say() { printf '%s\n' "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

TMP=""
cleanup() {
  if [ -n "$TMP" ] && [ -d "$TMP" ]; then rm -rf "$TMP"; fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM HUP

fetch() { # fetch URL OUTFILE   (https only, also for redirects)
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --retry 2 --connect-timeout 15 --max-time 600 -o "$2" "$1"
}

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    die "neither shasum nor sha256sum was found"
  fi
}

# version_has_app 0.2.0 -> true when the version is 0.2.0 or newer. Releases before 0.2.0
# (v0.1.0) have no "app" form, so the double-click launcher and the page would not work.
version_has_app() {
  v="${1%%[-+]*}"
  oldifs="$IFS"; IFS=.
  # shellcheck disable=SC2086
  set -- $v
  IFS="$oldifs"
  major="${1:-0}"; minor="${2:-0}"
  case "$major$minor" in ""|*[!0-9]*) return 1 ;; esac
  [ "$major" -ge 1 ] || [ "$minor" -ge 2 ]
}

main() {
  [ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS only (this is $(uname -s)). Setup guide: https://surc.online/apps/tabband/setup/"
  [ -n "${HOME:-}" ] && [ -d "$HOME" ] || die "HOME is not set"
  if [ "$(id -u)" = "0" ]; then die "do not run this as root (no sudo needed)"; fi
  for c in curl unzip awk uname mktemp; do
    command -v "$c" >/dev/null 2>&1 || die "$c was not found"
  done

  # The program needs macOS 13 or newer. If the version can not be read, carry on.
  # (SYSTEM_VERSION_COMPAT=1 in the user's shell would make every newer macOS say 10.16.)
  macos="$(SYSTEM_VERSION_COMPAT=0 sw_vers -productVersion 2>/dev/null || true)"
  major="${macos%%.*}"
  case "$major" in
    ""|*[!0-9]*) ;;
    *)
      if [ "$major" -lt 13 ]; then
        die "macOS 13 or newer is needed (this Mac has $macos). Nothing was installed.
  Setup guide: https://surc.online/apps/tabband/setup/"
      fi ;;
  esac

  case "$(uname -m)" in
    arm64|aarch64) arch=arm64 ;;
    x86_64|amd64) arch=amd64 ;;
    *) die "unsupported CPU: $(uname -m)" ;;
  esac
  # A shell started under Rosetta reports x86_64 on an Apple silicon Mac. Prefer the native build.
  if [ "$arch" = "amd64" ] && [ "$(sysctl -in hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then
    arch=arm64
  fi
  say "CPU: $arch"

  TMP="$(mktemp -d "${TMPDIR:-/tmp}/tabband-relay.XXXXXX")"

  # ---- which version ----
  if [ -n "${TABBAND_RELAY_VERSION:-}" ]; then
    ver="${TABBAND_RELAY_VERSION#v}"
  else
    # /releases/latest redirects to /releases/tag/<tag>; read the tag from the final URL.
    final="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSLI --retry 2 --connect-timeout 15 --max-time 60 \
      -o /dev/null -w '%{url_effective}' "$GH/$REPO/releases/latest")" || die "could not reach GitHub"
    tag="${final##*/}"
    ver="${tag#v}"
  fi
  case "$ver" in
    ""|*[!0-9A-Za-z._-]*) die "unexpected version string: $ver" ;;
  esac
  case "$ver" in [0-9]*) ;; *) die "unexpected version string: $ver" ;; esac
  say "Version: $ver"
  # Stop before downloading or placing anything when this release has no "app" form.
  version_has_app "$ver" || die "version $ver has no \"app\" form (0.2.0 or newer is needed). Nothing was installed.
  Get a newer release, or use the zip: https://surc.online/apps/tabband/setup/"

  zip_name="tabband-relay-$ver-macos.zip"
  base="$GH/$REPO/releases/download/v$ver"
  say "Downloading $zip_name ..."
  fetch "$base/$zip_name" "$TMP/$zip_name" || die "download failed: $base/$zip_name"
  fetch "$base/SHA256SUMS.txt" "$TMP/SHA256SUMS.txt" || die "download failed: $base/SHA256SUMS.txt"

  # ---- check SHA-256 (stop before touching anything if it differs) ----
  want="$(awk -v n="$zip_name" '{f=$2; sub(/^\*/,"",f); if (f==n) {print tolower($1); exit}}' "$TMP/SHA256SUMS.txt")"
  [ -n "$want" ] || die "$zip_name is not listed in SHA256SUMS.txt"
  got="$(sha256_of "$TMP/$zip_name")"
  if [ "$want" != "$got" ]; then
    die "SHA-256 does not match. Nothing was installed.
  expected: $want
  actual:   $got"
  fi
  say "SHA-256 OK"

  # ---- unpack into the temp folder ----
  mkdir "$TMP/x"
  unzip -q "$TMP/$zip_name" -d "$TMP/x" || die "could not unpack the zip"
  src="$(find "$TMP/x" -type f \( -name "studio-relay-darwin-$arch" -o -name "tabband-relay-darwin-$arch" \) | head -n 1)"
  [ -n "$src" ] || die "the zip has no program for darwin-$arch"
  srcdir="$(dirname "$src")"
  topdir="$srcdir"
  [ -f "$topdir/LICENSE" ] || topdir="$(dirname "$srcdir")"

  # ---- install folder; do not replace a running copy ----
  dest="$HOME/Applications/$APP_DIR_NAME"
  # Also the zip version ("studio-relay"): it holds the same port range and the same settings.
  if command -v pgrep >/dev/null 2>&1; then
    for running in "$BIN_NAME" studio-relay; do
      if pgrep -x -u "$(id -u)" "$running" >/dev/null 2>&1; then
        die "$running is running (TABband Relay, or the zip version). Stop it first, then run this again. Nothing was installed.
  To stop it: press \"Stop the relay\" on its page (if you closed the page, start the relay again and the page reopens), or press Ctrl+C in its window."
      fi
    done
    # The zip version runs as "studio-relay-darwin-<cpu>": longer than the name pgrep -x can see,
    # so look at the whole command line.
    if pgrep -f -u "$(id -u)" "studio-relay-darwin-(arm64|amd64)" >/dev/null 2>&1; then
      die "The zip version of the relay is running. Stop it first, then run this again. Nothing was installed.
  To stop it: press \"Stop the relay\" on its page, or press Ctrl+C in its window."
    fi
  fi
  mkdir -p "$dest"
  cp "$src" "$dest/.$BIN_NAME.new"
  chmod 755 "$dest/.$BIN_NAME.new"
  mv -f "$dest/.$BIN_NAME.new" "$dest/$BIN_NAME"
  for f in LICENSE NOTICE THIRD-PARTY-NOTICES; do
    if [ -f "$topdir/$f" ]; then cp "$topdir/$f" "$dest/$f"; fi
  done
  printf '%s\n' "$ver" > "$dest/VERSION"

  # ---- double-click launcher ----
  cmd_file="$dest/TABband Relay.command"
  {
    printf '#!/bin/sh\n'
    printf 'cd "$(dirname "$0")" || exit 1\n'
    printf 'exec ./%s app\n' "$BIN_NAME"
  } > "$cmd_file"
  chmod 755 "$cmd_file"

  # ---- command in ~/.local/bin ----
  # Replace only a link we made (one that points into our own folder). Anything else with
  # that name (a file, or a link to something else) is not ours: leave it and say so.
  # The link is a convenience: if it can not be made, the install is still complete.
  link="$HOME/.local/bin/$BIN_NAME"
  link_note=""
  if ! mkdir -p "$HOME/.local/bin" 2>/dev/null; then
    link_note="$HOME/.local/bin could not be made; no link was added."
  elif [ -L "$link" ]; then
    target="$(readlink "$link" || true)"
    case "$target" in
      "$dest"/*) ln -sf "$dest/$BIN_NAME" "$link" || link_note="could not renew $link." ;;
      *) link_note="$link already points somewhere else ($target); it was left as it is." ;;
    esac
  elif [ -e "$link" ]; then
    link_note="$link already exists and is not a link made by this installer; it was left as it is."
  else
    ln -s "$dest/$BIN_NAME" "$link" 2>/dev/null || link_note="could not make $link."
  fi

  say ""
  say "Installed: $dest"
  say "  Next time: double-click \"TABband Relay.command\" in that folder."
  if [ -n "$link_note" ]; then say "  Note: $link_note"; fi
  say "  To update: run the same one-line command again."
  say "  To remove: stop the relay, then delete these:"
  say "    $dest"
  if [ -z "$link_note" ]; then say "    $link"; fi
  say "    $HOME/Library/Application Support/studio-relay   (settings and paired phones)"

  # A file saved by curl has no quarantine mark, so macOS does not ask. If a mark is there anyway
  # (for example the file went through a browser), we only say so. We do not remove it.
  if command -v xattr >/dev/null 2>&1 && xattr -p com.apple.quarantine "$dest/$BIN_NAME" >/dev/null 2>&1; then
    say ""
    say "Note: macOS marked the program as downloaded, so it may ask you to confirm the first start"
    say "(System Settings > Privacy & Security > Open Anyway)."
  fi

  if [ "${TABBAND_RELAY_NO_START:-}" = "1" ]; then
    say "Not started (TABBAND_RELAY_NO_START=1)."
    return 0
  fi

  say ""
  say "Starting TABband Relay. Your browser opens the setup page."
  log="$dest/last-start.log"
  # The log holds the address of the setup page, which contains its key: only you may read it.
  (umask 077 && : >>"$log") && chmod 600 "$log"
  # Keep it running when Terminal is closed: HUP is ignored, and (with the perl that comes with
  # macOS) it gets its own session, so Terminal does not count it as a process of this window.
  # (Not nohup: on macOS it can fail with "can't detach from console".)
  # stdin is closed: nothing is read from this script.
  set -- "$dest/$BIN_NAME" app
  if command -v perl >/dev/null 2>&1; then
    set -- perl -MPOSIX -e 'POSIX::setsid(); exec { $ARGV[0] } @ARGV; exit 127' "$@"
  fi
  (trap '' HUP; exec "$@" </dev/null >"$log" 2>&1) &
  pid=$!
  sleep 2
  if kill -0 "$pid" 2>/dev/null; then
    say "Running. You can close this Terminal window."
    say "Stop it with the \"Stop the relay\" button on the page."
    say "macOS may ask whether TABband Relay may accept incoming network connections: choose Allow."
    return 0
  fi
  rc=0
  wait "$pid" || rc=$?
  if [ "$rc" = "0" ]; then
    say "TABband Relay was already running; its page was opened."
    return 0
  fi
  say "It stopped right away (exit code $rc). Log ($log):" >&2
  tail -n 20 "$log" >&2 || true
  return 1
}

# Keep this the last line: a download cut short runs nothing. stdin is closed so that no command
# inside can read the rest of the script from the "curl | sh" pipe.
main </dev/null
