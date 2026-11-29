#!/usr/bin/env bash
# Renders the BarShelf window, onboarding, popup and menu bar cards to PNGs
# in English and Korean, light and dark, from a development build.
#
#   scripts/screenshot-hub.sh <out-dir> [--live] [--real-data] [--first-run] [--only <prefix>]
#
# --live       approve and refresh the scratch home's widgets first, so cards
#              show readings instead of their empty state
# --real-data  start the scratch home from a copy of your installed widgets,
#              prefs and approvals (read only; nothing is written back)
# --first-run  what a new person sees: the app seeds its own starters into an
#              empty home, as a packaged app does (the build runs beside a
#              copy of the checkout's widgets as its bundled resources, from a
#              folder with no ./widgets), approves nothing, writes each
#              starter's reading to first-run.txt and renders
#              first-run-menubar-settings-preview (Settings' preview of the
#              menu bar, not the live status item); fails when a starter has
#              no reading. Not with --live or --real-data
# BARSHELF_SHOT_CARD_TEXT_SIZE=standard|large|extraLarge sets popup/card type.
# BARSHELF_SHOT_INCREASE_CONTRAST=1 selects the high-contrast ink swatch.
# --only card-contrast renders card fill and before/after secondary ink swatches.
# --only card-text-size also captures Large half-width and expanded Extra Large permission cards.
#
# Output: <out-dir>/{en,ko}-{light,dark}/*.png
set -euo pipefail

out=${1:?usage: scripts/screenshot-hub.sh <out-dir> [--live] [--real-data] [--first-run] [--only <prefix>]}
shift
extra=()
real=0
first=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --live) extra+=(--live) ;;
    --real-data) real=1 ;;
    --first-run) first=1; extra+=(--first-run) ;;
    --only)
      if [[ $# -lt 2 || -z $2 || $2 == --* ]]; then
        echo "--only needs a shot name prefix, e.g. --only popup" >&2
        exit 2
      fi
      extra+=(--only "$2"); shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift
done

live=0
for flag in "${extra[@]+"${extra[@]}"}"; do
  if [[ $flag == --live ]]; then live=1; fi
done
# A first run starts from an empty home and approves nothing: it cannot also
# copy your widgets in, or approve everything first.
if [[ $first == 1 && ( $real == 1 || $live == 1 ) ]]; then
  echo "--first-run starts from an empty home with nothing approved; it cannot be combined with --real-data or --live" >&2
  exit 2
fi

# Scratch folders go however the script ends, a failed app or grep included.
stage=""
home=""
cleanup() {
  [[ -n $stage ]] && rm -rf "$stage"
  [[ -n $home ]] && rm -rf "$home"
  return 0
}
trap cleanup EXIT

cd "$(dirname "$0")/.."
swift build --product barshelf-app >/dev/null
bin=$(swift build --show-bin-path)
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$bin"
# The source language has no compiled table; without its folder the bundle
# offers only Korean and "-AppleLanguages (en)" falls back to it.
mkdir -p "$bin/en.lproj"
root=$(pwd)

# A packaged app finds its starters in Contents/Resources/widgets; a
# development build's resources are the folder its binary is in. So the
# first-run build is a copy of the binary in a staging folder that holds the
# build's other products and a copy of the checkout's widgets.
app="$bin/barshelf-app"
if [[ $first == 1 ]]; then
  stage=$(mktemp -d "${TMPDIR:-/tmp}/barshelf-first-run.XXXXXX")
  for item in "$bin"/*.lproj "$bin"/*.bundle; do
    [[ -e $item ]] && ln -s "$item" "$stage/"
  done
  cp "$bin/barshelf-app" "$stage/"
  cp -R "$root/widgets" "$stage/widgets"
  app="$stage/barshelf-app"
fi

mkdir -p "$out"
out=$(cd "$out" && pwd)
# A home seeded by the app itself, for one run: the shots after the first-run
# ones approve widgets and fill the menu bar, so light and dark each start
# from an empty home of their own.
for lang in en ko; do
  home=$(mktemp -d "${TMPDIR:-/tmp}/barshelf-shot-home.XXXXXX")
  if [[ $real == 1 ]]; then
    src="$HOME/Library/Application Support/BarShelf"
    dst="$home/Library/Application Support/BarShelf"
    mkdir -p "$dst"
    cp -R "$src/widgets" "$dst/"
    for f in permissions.json prefs.json app-prefs.json; do
      [[ -f "$src/$f" ]] && cp "$src/$f" "$dst/"
    done
  fi
  for look in light dark; do
    flags=("${extra[@]+"${extra[@]}"}")
    [[ $look == dark ]] && flags+=(--dark)
    if [[ $first == 1 ]]; then
      rm -rf "$home"
      home=$(mktemp -d "${TMPDIR:-/tmp}/barshelf-shot-home.XXXXXX")
      # From the empty home: a run that finds the checkout's ./widgets is a
      # development run, which seeds nothing.
      # Exits 3 when a starter shows no reading; the log is kept either way.
      status=0
      log=$(cd "$home" && CFFIXED_USER_HOME="$home" "$app" screenshot-hub "$out/$lang-$look" \
        "${flags[@]}" -AppleLanguages "($lang)") || status=$?
      mkdir -p "$out/$lang-$look"
      printf '%s\n' "$log" | grep -E '^(first-run|g4|wx):' > "$out/$lang-$look/first-run.txt" || true
      if [[ $status != 0 ]]; then
        echo "first run failed ($lang-$look, exit $status); see $out/$lang-$look/first-run.txt" >&2
        exit "$status"
      fi
    else
      CFFIXED_USER_HOME="$home" "$app" screenshot-hub "$out/$lang-$look" \
        "${flags[@]+"${flags[@]}"}" -AppleLanguages "($lang)" >/dev/null
    fi
    echo "$out/$lang-$look"
  done
  rm -rf "$home"
done
