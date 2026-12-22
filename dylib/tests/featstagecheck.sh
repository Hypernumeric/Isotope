#!/bin/sh
# Tests the plugin part of compat_run.sh.
set -e
SRC="${1:-$(dirname "$0")/../feats/compat_run.sh}"
[ -f "$SRC" ] || { echo "featstagecheck: $SRC not present, skipped"; exit 0; }

block=$(sed -n '/^np_feat_dir=/,/^NP_FEAT_LIST$/p' "$SRC")
case "$block" in
  *np_feat_stage*np_feat_over*) ;;
  *) echo "FAIL: the plugin loop was not found in $SRC"; exit 1 ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/featstagecheck.XXXXXXXX")
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
feats="$work/Library/Application Support/notproton/plugins"
sys32="$work/pfx/drive_c/windows/system32"
mkdir -p "$work/stage" "$sys32" "$feats" "$work/lib"
printf 'ours\n' > "$work/stage/d3d11.dll"
printf 'ours\n' > "$work/stage/dxgi.dll"
printf 'dylib\n' > "$work/lib/feat.dylib"
printf '%s\n' "$block" > "$work/block.sh"

conf() {
  cat > "$feats/$1"
}
reset() {
  rm -f "$feats"/*.conf "$work"/pwned*
  restore
}
restore() {
  rm -rf "$work/pfx/.isotope-renderer-v1"
  rm -rf "$work/pfx/.notproton-staged"
  printf 'shipped\n' > "$sys32/d3d11.dll"
  rm -f "$sys32/dxgi.dll" "$sys32/winemetal.dll"
}
# Output: line 1 WINEDLLOVERRIDES, line 2 the dylibs, then the env lines.
run() {
  # shellcheck disable=SC2016 # expanded by the inner shell
  env -i PATH="$PATH" HOME="$work" np_support="$work/Library/Application Support/notproton" \
    verb=waitforexitandrun log="$work/log" WINEPREFIX="$work/pfx" WINEDLLOVERRIDES="steamclient=n;lsteamclient=b" "$@" \
    sh -c 'set -e
      if [ "$NP_TEST_ROUTE" = 1 ]; then . "$1/select.sh"; fi
      . "$1/block.sh"
      if [ "$NP_TEST_ROUTE" = 1 ]; then
        . "$1/audio.sh"
        [ "$wine_unix" = "$CX_ROOT/lib/wine/x86_64-unix" ] || exit 1
        [ "$WINELOADER" = "$wine_unix/wine" ] || exit 1
        case "$WINESERVER" in "$CX_ROOT/bin/wineserver"|"$CX_ROOT/bin/wineserver-x86") ;; *) exit 1 ;; esac
        printf "%s|%s|%s|%s" "$CX_ROOT" "$np_profile_id" "$np_profile_audio" "$WINEDLLOVERRIDES"
      else
        printf "%s\n%s\n%s" "$WINEDLLOVERRIDES" "$np_feat_dylibs" "$np_feat_envs"
      fi' \
    sh "$work"
}
line() {
  printf '%s\n' "$1" | sed -n "$2p"
}

fail=0
ok() { if [ "$2" = "$3" ]; then echo "  ok    $1"; else
  echo "  FAIL  $1 (want [$3], got [$2])"; fail=1; fi; }

reset
conf 50-test.conf <<EOF
key = NOTPROTON_TESTFEAT
label = Test
section = dev
on = 1
stage = $work/stage
overrides = d3d11,dxgi=n
EOF
ln "$sys32/d3d11.dll" "$work/link.dll"
out=$(run NOTPROTON_TESTFEAT=1)
ok "the staged DLL replaces the shipped one" "$(cat "$sys32/d3d11.dll")" "ours"
ok "every file in the directory is staged" "$(cat "$sys32/dxgi.dll")" "ours"
ok "staging does not write through the old file" "$(cat "$work/link.dll")" "shipped"
ok "the overrides are appended, not assigned" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;d3d11,dxgi=n"

inode=$(stat -f %i "$sys32/d3d11.dll")
run NOTPROTON_TESTFEAT=1 > /dev/null
ok "an unchanged DLL is left alone" "$(stat -f %i "$sys32/d3d11.dll")" "$inode"
printf 'clobbered\n' > "$sys32/d3d11.dll"
run NOTPROTON_TESTFEAT=1 > /dev/null
ok "a DLL a game overwrote is put back" "$(cat "$sys32/d3d11.dll")" "ours"
run NOTPROTON_TESTFEAT=0 >/dev/null
ok "a restaged external edit is recoverable" "$(cat "$sys32/d3d11.dll")" clobbered

restore
out=$(run NOTPROTON_TESTFEAT=0)
ok "a plugin switched off stages nothing" "$(cat "$sys32/d3d11.dll")" "shipped"
ok "and adds no overrides" "$(line "$out" 1)" "steamclient=n;lsteamclient=b"

sed "s|^stage = .*|stage = $work/missing|" "$feats/50-test.conf" > "$work/x.conf"
mv -f "$work/x.conf" "$feats/50-test.conf"
out=$(run NOTPROTON_TESTFEAT=1)
ok "a missing stage directory still launches" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;d3d11,dxgi=n"

reset
printf 'key = NOTPROTON_CR\r\nlabel = CR\r\non = 1 \r\noverrides = cr=n\r\n' > "$feats/10-cr.conf"
out=$(run NOTPROTON_CR=1)
ok "trailing whitespace and CR are trimmed" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;cr=n"

reset
conf 10-first.conf <<EOF
key = NOTPROTON_DUP
label = First
overrides = first=n
EOF
conf 20-second.conf <<EOF
key = NOTPROTON_DUP
label = Second
overrides = second=n
EOF
out=$(run NOTPROTON_DUP=1)
ok "the first file for a key wins" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;first=n"

reset
conf 10-nolabel.conf <<EOF
key = NOTPROTON_NOLABEL
overrides = nolabel=n
EOF
conf 20-section.conf <<EOF
key = NOTPROTON_SECTION
label = Section
section = other
overrides = section=n
EOF
out=$(run NOTPROTON_NOLABEL=1 NOTPROTON_SECTION=1)
ok "a plugin needs a label and the dev section" "$(line "$out" 1)" "steamclient=n;lsteamclient=b"

reset
conf 10-evil.conf <<EOF
key = NOTPROTON_A:-}\$(touch $work/pwned-key)\${X
label = Evil
EOF
conf 20-env.conf <<EOF
key = NOTPROTON_ENV
label = Env
env = AB\$(touch $work/pwned-env)=1
env = NOVALUE
env = lower=1
env = GOOD=a "b" \$(touch $work/pwned-value) \$HOME/x\$HOMEy
env = TILDE=~/build/a.dll
env = MID=a~/b
env = LATER=2
EOF
out=$(run NOTPROTON_ENV=1)
ok "a key is never evaluated" "$(find "$work" -name 'pwned*' | wc -l | tr -d ' ')" "0"
ok "env lines are kept newest first, with \$HOME filled in" \
  "$(line "$out" 3)|$(line "$out" 4)|$(line "$out" 5)|$(line "$out" 6)" \
  "LATER=2|MID=a~/b|TILDE=$work/build/a.dll|GOOD=a \"b\" \$(touch $work/pwned-value) $work/x${work}y"
ok "bad env names are logged" "$(grep -c 'NOTPROTON_ENV skips env' "$work/log")" "3"

reset
conf 10-parent.conf <<EOF
key = NOTPROTON_PARENT
label = Parent
requires = $work/lib/missing.dylib
requires = $work/lib/feat.dylib
inject = 1
EOF
conf 20-child.conf <<EOF
key = NOTPROTON_CHILD
label = Child
depends = NOTPROTON_PARENT
overrides = child=n
EOF
out=$(run NOTPROTON_PARENT=1 NOTPROTON_CHILD=1)
ok "the first existing requires is injected" "$(line "$out" 2)" "$work/lib/feat.dylib"
ok "a child of an active parent applies" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;child=n"
out=$(run NOTPROTON_CHILD=1)
ok "a child of a parent switched off does not" "$(line "$out" 1)" "steamclient=n;lsteamclient=b"
rm -f "$work/lib/feat.dylib"
out=$(run NOTPROTON_PARENT=1 NOTPROTON_CHILD=1)
ok "nor does a child of a parent not installed" "$(line "$out" 1)|$(line "$out" 2)" "steamclient=n;lsteamclient=b|"
printf 'dylib\n' > "$work/lib/feat.dylib"

reset
# Distinct DLLs expose both writes even when DXVK stages last.
mkdir "$work/dxmt" "$work/dxvk"
printf 'dxmt\n' > "$work/dxmt/d3d11.dll"
printf 'dxvk\n' > "$work/dxvk/dxgi.dll"
conf 10-dxmt.conf <<EOF
key = NOTPROTON_DXMT
label = DXMT
stage = $work/dxmt
overrides = d3d11=n
env = DXMT_TEST=1
EOF
conf 20-dxvk.conf <<EOF
key = NOTPROTON_DXVK
label = DXVK
requires = $work/dxvk/dxgi.dll
stage = $work/dxvk
overrides = dxgi=n
EOF
conf 30-dependent.conf <<EOF
key = NOTPROTON_CHILD
label = DXMT child
depends = NOTPROTON_DXMT
overrides = child=n
EOF
check_renderers() {
  restore
  out=$(run NOTPROTON_DXVK="$2" NOTPROTON_DXMT="$3" NOTPROTON_CHILD=1)
  ok "$1: staged DLLs" "$(cat "$sys32/d3d11.dll")|$(cat "$sys32/dxgi.dll" 2>/dev/null || echo absent)" "$4"
  ok "$1: overrides and dependencies" "$(line "$out" 1)" "steamclient=n;lsteamclient=b$5"
  ok "$1: plugin environment" "$(line "$out" 3)" "$6"
}
check_renderers 'neither renderer' 0 0 'shipped|absent' '' ''
check_renderers 'DXMT only' 0 1 'dxmt|absent' ';d3d11=n;child=n' 'DXMT_TEST=1'
check_renderers 'DXVK only' 1 0 'shipped|dxvk' ';dxgi=n' ''
check_renderers 'both select DXVK' 1 1 'shipped|dxvk' ';dxgi=n' ''
# Reuse one prefix across switches, including shared and renderer-only DLLs.
(
  prefix="$work/switch prefix"
  system="$prefix/drive_c/windows/system32"
  mkdir -p "$system"
  printf 'wine\n' > "$system/d3d11.dll"
  printf 'custom\n' > "$system/winemetal.dll"
  printf 'dxvk\n' > "$work/dxvk/d3d11.dll"
  for dll in winemetal nvngx nvapi64; do printf 'dxmt\n' > "$work/dxmt/$dll.dll"; done
  cp "$work/dxmt/nvngx.dll" "$system/nvngx.dll"
  switch() { run WINEPREFIX="$prefix" NOTPROTON_DXVK="$1" NOTPROTON_DXMT="$2" >/dev/null; }
  blocked() {
    : > "$work/log"
    if switch "$1" "$2"; then
      echo "  FAIL  launch continued: $3"
      fail=1
    else
      ok "launch blocked: $3" "$(grep -Fc "$3" "$work/log")" 1
    fi
    ok "no overrides after $3" "$(grep -c 'adds overrides' "$work/log")" 0
  }
  value() { cat "$system/$1.dll" 2>/dev/null || echo absent; }
  switch 0 1
  ok 'DXMT replaces original and adds helper' "$(value d3d11)|$(value winemetal)|$(value nvapi64)" 'dxmt|dxmt|dxmt'
  inode=$(stat -f %i "$system/d3d11.dll")
  switch 0 1
  ok 'same renderer does not rewrite' "$(stat -f %i "$system/d3d11.dll")" "$inode"
  switch 1 1
  ok 'DXVK priority restores and removes DXMT-only DLLs' "$(value d3d11)|$(value winemetal)|$(value nvapi64)" 'dxvk|custom|absent'
  ok 'matching preexisting file was never owned' "$(value nvngx)" dxmt
  switch 0 0
  ok 'off restores original across both renderers' "$(value d3d11)|$(value dxgi)" 'wine|absent'
  switch 1 0
  switch 0 1
  ok 'reverse switch removes DXVK-only file' "$(value d3d11)|$(value dxgi)" 'dxmt|absent'
  printf 'edited\n' > "$system/d3d11.dll"
  blocked 1 0 'externally changed: d3d11.dll'
  blocked 0 0 'externally changed: d3d11.dll'
  ok 'switch and off preserve edits' "$(value d3d11)" edited
  mv "$system/d3d11.dll" "$prefix/saved-edit"
  cp "$work/dxmt/d3d11.dll" "$system/d3d11.dll"
  out=$(run WINEPREFIX="$prefix" NOTPROTON_DXVK=1)
  ok 'retry after restoring owned DLL' "$(value d3d11)|$(value dxgi)|$(value winemetal)|$(line "$out" 1)" 'dxvk|dxvk|custom|steamclient=n;lsteamclient=b;dxgi=n'
  # Wine can restore a stock DLL before the launcher changes renderers.
  switch 0 1
  printf 'wine\n' > "$system/d3d11.dll"
  switch 1 0
  ok 'DXVK replaces externally restored original' "$(value d3d11)|$(value dxgi)|$(value winemetal)" 'dxvk|dxvk|custom'
  switch 0 0
  ok 'original survives restored-DLL round trip' "$(value d3d11)|$(value dxgi)" 'wine|absent'
  switch 0 1
  printf 'wine\n' > "$system/d3d11.dll"
  switch 0 0
  ok 'off accepts externally restored original' "$(value d3d11)" wine
  switch 0 1
  mv "$system/nvapi64.dll" "$prefix/missing-helper"
  blocked 1 0 'externally changed: nvapi64.dll'
  mv "$prefix/missing-helper" "$system/nvapi64.dll"
  switch 0 0
  printf 'user\n' > "$system/winemetal.dll"
  switch 0 0
  ok 'off ignores edits to released DLLs' "$(value winemetal)" user
  printf 'custom\n' > "$system/winemetal.dll"
  mv "$feats/10-dxmt.conf" "$work/saved.conf"
  sed '/^stage =/d' "$work/saved.conf" > "$feats/10-dxmt.conf"
  blocked 0 1 'NOTPROTON_DXMT has no stage directory'
  mv "$work/saved.conf" "$feats/10-dxmt.conf"
  mv "$work/dxmt" "$work/saved-stage"
  blocked 0 1 'stage directory'
  ln -s saved-stage "$work/dxmt"
  blocked 0 1 'stage directory'
  unlink "$work/dxmt"
  mkdir "$work/dxmt"
  blocked 0 1 'no renderer DLLs'
  rmdir "$work/dxmt"
  mv "$work/saved-stage" "$work/dxmt"
  ln -s "$system/d3d11.dll" "$system/d3d10core.dll"
  printf 'dxmt\n' > "$work/dxmt/d3d10core.dll"
  blocked 0 1 "unsafe file $system/d3d10core.dll"
  ok 'renderer skips linked DLL' "$([ -L "$system/d3d10core.dll" ] && echo linked)" linked
  unlink "$system/d3d10core.dll"
  switch 0 1
  mv "$prefix/drive_c" "$prefix/real"
  blocked 0 1 'system32'
  ln -s real "$prefix/drive_c"
  blocked 1 0 'system32'
  ok 'linked parent blocks staging and cleanup' "$(value dxgi)|$(value nvapi64)" 'absent|dxmt'
  unlink "$prefix/drive_c"
  mv "$prefix/real" "$prefix/drive_c"
  state="$prefix/.isotope-renderer-v1"
  mv "$state" "$prefix/real-state"
  ln -s real-state "$state"
  blocked 0 0 'unsafe renderer state'
  ok 'linked state is not trusted' "$(value nvapi64)" dxmt
  unlink "$state"
  mv "$prefix/real-state" "$state"
  mv "$state/winemetal.dll" "$prefix/saved-backup"
  printf 'bad\n' > "$state/winemetal.dll"
  blocked 0 0 'bad renderer backup: winemetal.dll'
  ok 'corrupt backup cannot replace a DLL' "$(value winemetal)" dxmt
  mv "$prefix/saved-backup" "$state/winemetal.dll"
  switch 0 1
  printf 'bad\n' > "$state/nvapi64.dll.sha256"
  blocked 0 0 'bad renderer backup: nvapi64.dll'
  ok 'corrupt receipt cannot authorize removal' "$(value nvapi64)" dxmt
  [ "$fail" -eq 0 ]
)
rm -f "$work/dxvk/d3d11.dll"
for dll in winemetal nvngx nvapi64 d3d10core; do rm -f "$work/dxmt/$dll.dll"; done
# Exercise the actual selector, plugin loop and Deathwing audio rule together.
sed -n '/^CX_ROOT=/,/^export CX_ROOT$/p' "$SRC" > "$work/select.sh"
sed -n '/^if .*np_profile_audio.*xaudio2_7/,/^fi$/p' "$SRC" > "$work/audio.sh"
touch "$sys32/xaudio2_7.dll"
support=${feats%/*}
build=winehq-staging-11.18
stock="$support/runners/crossover-$build/CrossOver"
shared="$support/variants/$build/dxmt-v0.80/CrossOver"
dw="$support/deathwing-dxmt-816090/CrossOver"
dow="$support/dow4-dxmt-2272360/CrossOver"
builtin=';d3d10core,d3d11,dxgi,winemetal=b'
audio=';xaudio2_7=n,b'
primary="$work/Library/Application Support/Steam/steamapps/compatdata"
secondary="$work/External Drive/Steam Library/steamapps/compatdata"
route() {
  restore
  out=$(run NOTPROTON_DXVK="$2" NOTPROTON_DXMT="$3" np_build="${8:-$build}" app_id="$1" \
    STEAM_COMPAT_DATA_PATH="${9-$primary/$1/}" NP_TEST_ROUTE=1)
  ok "$1 DXVK=$2 DXMT=$3 $7" "$out" "$4|$5|steamclient=n;lsteamclient=b$6"
}
route 816090 0 1 "$stock" '-|-' ';d3d11=n' 'no variant or legacy'
for root in "$dw" "$dow"; do
  mkdir -p "$root/lib/wine/x86_64-unix"
  touch "$root/lib/wine/x86_64-unix/wine"
  chmod +x "$root/lib/wine/x86_64-unix/wine"
done
route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" legacy
route 2272360 0 1 "$dow" '2272360|-' "$builtin" legacy
secondary_routes() {
  for slash in '' /; do
    route 816090 0 1 "$1" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" "secondary $3$slash" "$build" "$secondary/816090$slash"
    route 2272360 0 1 "$2" '2272360|-' "$builtin" "secondary $3$slash" "$build" "$secondary/2272360$slash"
  done
}
secondary_routes "$dw" "$dow" legacy

act="$work/Library/Application Support/notproton/profiles/active.tsv"
mkdir -p "${act%/*}"
# Absent file: packaged defaults apply.
route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" 'legacy defaults'
# Valid replacement: DXMT fallback with audio -, runner stays selected.
printf '816090\twinehq-staging-11.18\tdxmt\tdeathwing-dxmt-816090\t-\n' > "$act"
route 816090 0 1 "$dw" '816090|-' "$builtin" 'active replacement'
# Empty file: no game-specific routing.
: > "$act"
route 816090 0 1 "$stock" '-|-' ';d3d11=n' 'empty active'
# Malformed file: no game-specific routing.
printf 'garbage\n' > "$act"
route 816090 0 1 "$stock" '-|-' ';d3d11=n' 'malformed active'
# Symlinked file: no game-specific routing.
rm -f "$act"
printf '816090\twinehq-staging-11.18\tdxmt\tdeathwing-dxmt-816090\t-\n' > "$work/real.tsv"
ln -s "$work/real.tsv" "$act"
route 816090 0 1 "$stock" '-|-' ';d3d11=n' 'symlinked active'
rm -f "$act"
# DXVK precedence preserved over the active file.
printf '816090\twinehq-staging-11.18\tdxmt\tdeathwing-dxmt-816090\t-\n' > "$act"
route 816090 1 1 "$stock" '-|-' ';dxgi=n' 'dxvk precedence'
rm -f "$act"

wine="$shared/lib/wine"
bridge="$support/bridge"
clients='x86_64-unix/lsteamclient.so i386-windows/lsteamclient.dll x86_64-windows/lsteamclient.dll'
ntdlls='x86_64-windows/ntdll.dll i386-windows/ntdll.dll'
for file in $clients; do
  mkdir -p "$wine/${file%/*}" "$bridge/${file%/*}"
done
# Same opt-in inputs as DXMTVariantTests.preparedRunner; only modify copies.
if [ -n "${ISOTOPE_PREPARED:-}" ]; then
  prepared="$ISOTOPE_PREPARED/runners/crossover-$build/CrossOver/lib/wine"
  for file in x86_64-unix/wine $clients $ntdlls; do
    cp "$prepared/$file" "$wine/$file"
  done
  for file in $clients; do cp "$ISOTOPE_PREPARED/bridge/$file" "$bridge/$file"; done
  for dll in d3d10core d3d11 dxgi winemetal; do
    cp "$ISOTOPE_DXMT/x86_64-windows/$dll.dll" "$wine/x86_64-windows/"
  done
  cp "$ISOTOPE_DXMT/x86_64-unix/winemetal.so" "$wine/x86_64-unix/"
  cp "$ISOTOPE_DRIVER" "$wine/x86_64-unix/winemac.so"
else
  for file in $clients; do
    printf '%s\n' "$file" > "$bridge/$file"
    cp "$bridge/$file" "$wine/$file"
  done
  touch "$wine/x86_64-unix/wine"
  chmod +x "$wine/x86_64-unix/wine"
  # Pin disposable bytes in the extracted copy only. Keep the real checksum check.
  for file in $ntdlls x86_64-unix/winemac.so x86_64-unix/winemetal.so \
    x86_64-windows/d3d10core.dll x86_64-windows/d3d11.dll x86_64-windows/dxgi.dll x86_64-windows/winemetal.dll; do
    printf '%s\n' "$file" > "$wine/$file"
    hash=$(/usr/bin/shasum -a 256 < "$wine/$file")
    # A missing or swapped 11.18 pin must not accidentally pass with fixture bytes.
    case "$file" in
      x86_64-windows/ntdll.dll) pin=b6eb0b5ba4d489542a0e34b836e761a7843f60f22455b211a58696f3a55ee51a ;;
      i386-windows/ntdll.dll) pin=bc4dc54e969022a895cc4702b8e6c3a86b6e795c09d97bf7841b07b52b2965d5 ;;
      *) pin='[0-9a-f]*' ;;
    esac
    printf 's|^%s  %s$|%s  %s|\n' "$pin" "$file" "${hash%% *}" "$file" >> "$work/pins.sed"
  done
  route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" 'fixture rejected by production pins'
  sed -f "$work/pins.sed" "$work/select.sh" > "$work/fixture.sh"
  mv "$work/fixture.sh" "$work/select.sh"
  metal_hash=$(/usr/bin/shasum -a 256 < "$wine/x86_64-windows/winemetal.dll")
  sed "s/514245d533c750599614311a792c45ed600aef52948571d98c0fc70fd3df16e0/${metal_hash%% *}/g" "$work/block.sh" > "$work/fixture.sh"
  mv "$work/fixture.sh" "$work/block.sh"
fi
official_route() {
  tool=$1; game=$2; expected="$3|$4"; shift 4
  restore
  out=$(run np_tool_dir="$work/compatibilitytools.d/$tool" np_build="$build" np_flavor=rosetta app_id="$game" \
    STEAM_COMPAT_DATA_PATH="$primary/$game" NP_TEST_ROUTE=1 "$@")
  ok "official profile $tool $game ${1:-blank}" "$out" "$expected"
}
official_route isotope-proton 816090 "$shared" "816090|xaudio2_7:native-then-builtin|steamclient=n;lsteamclient=b$builtin$audio"
official_route isotope-proton 2272360 "$shared" "2272360|-|steamclient=n;lsteamclient=b$builtin"
official_route isotope-proton 816090 "$stock" '-|-|steamclient=n;lsteamclient=b' NOTPROTON_DXMT=0
official_route isotope-proton 816090 "$stock" '-|-|steamclient=n;lsteamclient=b;dxgi=n' NOTPROTON_DXVK=1
official_route isotope-proton-test 816090 "$stock" '-|-|steamclient=n;lsteamclient=b'
official_route isotope-proton 1966720 "$shared" "-|-|steamclient=n;lsteamclient=b$builtin"
# A valid empty table has no exceptions. An unreadable or malformed one may
# contain an opt-out: never treat a failed parse as permission to pick DXMT.
plain='-|-|steamclient=n;lsteamclient=b'
automatic="$plain$builtin"
: > "$act"
official_route isotope-proton 816090 "$shared" "$automatic"
printf '1966720\t%s\t-\t-\t-\n' "$build" > "$act"
official_route isotope-proton 1966720 "$stock" "$plain"
official_route isotope-proton 3533730 "$shared" "$automatic"
printf 'bad\n' >> "$act"
: > "$work/log"
official_route isotope-proton 3533730 "$stock" "$plain"
ok 'bad table explains skipped routing' "$(grep -Fc 'invalid or unreadable profile table' "$work/log")" 1
mv "$act" "$work/invalid.tsv"
ln -s "$work/real.tsv" "$act"
official_route isotope-proton 3533730 "$stock" "$plain"
unlink "$act"
# The user's graphics settings take precedence over automatic selection.
official_route isotope-proton 3533730 "$shared" "$automatic" NOTPROTON_DXMT=1
official_route isotope-proton 3533730 "$stock" "$plain" NOTPROTON_DXMT=0
official_route isotope-proton 3533730 "$stock" "$plain;dxgi=n" NOTPROTON_DXVK=1 NOTPROTON_DXMT=1
for renderer in wined3d d3dmetal dxvk; do
  official_route isotope-proton 3533730 "$stock" "$plain" CX_GRAPHICS_BACKEND="$renderer"
done
printf 'CX_GRAPHICS_BACKEND=wined3d\n' > "$support/defaults-rosetta"
official_route isotope-proton 1966720 "$stock" "$plain"
official_route isotope-proton 1966720 "$shared" "$automatic" CX_GRAPHICS_BACKEND=auto
official_route isotope-proton 1966720 "$shared" "$automatic" NOTPROTON_DXMT=1
printf 'CX_GRAPHICS_BACKEND=dxmt\n' > "$support/defaults-override-$build-rosetta"
official_route isotope-proton 1966720 "$shared" "$automatic"
rm -f "$support/defaults-rosetta" "$support/defaults-override-$build-rosetta"
official_route isotope-proton 3533730 "$stock" '-|-|D3D11=n,b' WINEDLLOVERRIDES=D3D11=n,b
official_route isotope-proton 3533730 "$shared" "-|-|foo=n$builtin" WINEDLLOVERRIDES=foo=n
# An activated DXVK profile is an exception, not another implicit DXMT game.
printf '3533730\t%s\tdxvk\t-\t-\n' "$build" > "$act"
official_route isotope-proton 3533730 "$stock" "$plain;dxgi=n"
official_route isotope-proton 3533730 "$stock" "$plain" NOTPROTON_DXVK=0
official_route isotope-proton 3533730 "$stock" "$plain" CX_GRAPHICS_BACKEND=wined3d
official_route isotope-proton 3533730 "$shared" "$automatic" NOTPROTON_DXMT=1
official_route isotope-proton 3533730 "$stock" "$plain" verb=run
rm -f "$act"
# Not in games.json: normal Steam IDs must not depend on a title list.
unseen=3141592653
official_route isotope-proton "$unseen" "$shared" "$automatic" \
  STEAM_COMPAT_DATA_PATH="$secondary/$unseen/" STEAM_COMPAT_APP_ID="$unseen" SteamAppId="$unseen"
official_route isotope-proton 459220 "$shared" "$automatic"
official_route isotope-proton-test "$unseen" "$stock" "$plain"
official_route isotope-proton "$unseen" "$stock" "$plain" np_flavor=fex
official_route isotope-proton "$unseen" "$support/runners/crossover-winehq-staging-11.17/CrossOver" "$plain" np_build=winehq-staging-11.17
for invalid in verb=run verb=runinprefix SteamAppId=816090 STEAM_COMPAT_APP_ID=2272360; do
  official_route isotope-proton "$unseen" "$stock" "$plain" "$invalid"
done
for invalid in 0 007 1a 4294967296 12345678901 "$unseen/pfx" "$unseen//"; do
  official_route isotope-proton "$invalid" "$stock" "$plain"
done
official_route isotope-proton "$unseen" "$stock" "$plain" STEAM_COMPAT_DATA_PATH="relative/steamapps/compatdata/$unseen"
# Reuse the prefix. Switching from the old explicit plugin must restore only
# managed files. Automatic mode requires neither a plugin nor its NV helpers.
auto_play() {
  run np_tool_dir="$work/compatibilitytools.d/isotope-proton" np_build="$build" np_flavor=rosetta \
    app_id="$unseen" STEAM_COMPAT_DATA_PATH="$primary/$unseen" NP_TEST_ROUTE=1 "$@"
}
restore
printf 'nv-helper\n' > "$work/dxmt/nvngx.dll"
run NOTPROTON_DXMT=1 >/dev/null
ok 'old plugin actually staged' "$(cat "$sys32/d3d11.dll")|$(cat "$sys32/nvngx.dll")" 'dxmt|nv-helper'
mv "$feats/10-dxmt.conf" "$work/retired.conf"
ok 'automatic without plugin' "$(auto_play)" "$shared|$automatic"
metal="$sys32/winemetal.dll"
metal_src="$wine/x86_64-windows/winemetal.dll"
ok 'automatic supplies missing WineMetal from selected variant' "$(cmp -s "$metal_src" "$metal" && echo yes)" yes
metal_inode=$(stat -f %i "$metal")
auto_play >/dev/null
ok 'unchanged WineMetal reused' "$(stat -f %i "$metal")" "$metal_inode"
rm "$metal"
ok 'missing owned WineMetal repaired on replay' "$(auto_play && cmp -s "$metal_src" "$metal" && echo yes)" "$shared|${automatic}yes"
ok 'previous plugin retired' "$(cat "$sys32/d3d11.dll")|$(cat "$sys32/nvngx.dll" 2>/dev/null || echo absent)" 'shipped|absent'
mv "$work/retired.conf" "$feats/10-dxmt.conf"
ok 'DXVK after automatic' "$(auto_play NOTPROTON_DXVK=1)" "$stock|$plain;dxgi=n"
ok 'DXVK actually staged' "$(cat "$sys32/dxgi.dll")" dxvk
ok 'automatic after DXVK' "$(auto_play)" "$shared|$automatic"
ok 'no stale DXVK or new NV helper' "$(cat "$sys32/dxgi.dll" 2>/dev/null || echo absent)|$(cat "$sys32/nvngx.dll" 2>/dev/null || echo absent)" 'absent|absent'
ok 'off after automatic' "$(auto_play NOTPROTON_DXMT=0)" "$stock|$plain"
ok 'original DLL preserved' "$(cat "$sys32/d3d11.dll")" shipped
ok 'off removes only supplied WineMetal' "$(test ! -e "$metal" && echo yes)" yes
restore
cp "$metal_src" "$metal"
auto_play >/dev/null
auto_play NOTPROTON_DXVK=1 >/dev/null
ok 'preexisting WineMetal survives switch' "$(cmp -s "$metal_src" "$metal" && echo yes)" yes
restore
printf 'custom' > "$metal"
if auto_play >/dev/null; then fail=1; fi
ok 'foreign WineMetal refused unchanged' "$(grep -c 'unmanaged WineMetal conflict' "$work/log")|$(cat "$metal")" '1|custom'
restore
ln -s "$metal_src" "$metal"
if auto_play >/dev/null; then fail=1; fi
ok 'linked WineMetal refused' "$(test -L "$metal" && echo yes)" yes
restore
# Backend filters follow the selected renderer. A child requiring the
# separate copy-in plugin cannot run if that plugin is not staged.
conf 40-shared.conf <<EOF
key = NOTPROTON_SHARED_TEST
label = Shared backend test
graphics_backends = dxmt
overrides = sharedtest=n
EOF
ok 'automatic DXMT runs backend-filtered plugins' \
  "$(auto_play NOTPROTON_SHARED_TEST=1)" "$shared|$plain;sharedtest=n$builtin"
ok 'shared backend only, no child of inactive plugin' \
  "$(auto_play NOTPROTON_DXMT=1 NOTPROTON_CHILD=1 NOTPROTON_SHARED_TEST=1)" "$shared|$plain;sharedtest=n$builtin"
rm -f "$feats/40-shared.conf"
rm -f "$work/dxmt/nvngx.dll"
check_shared() {
  route 816090 0 1 "$shared" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" shared
  route 2272360 0 1 "$shared" '2272360|-' "$builtin" shared
  secondary_routes "$shared" "$shared" shared
  for file in $clients $ntdlls; do
    case "$file" in */ntdll.dll) path="$wine/$file" ;; *) path="$bridge/$file" ;; esac
    mv "$path" "$path.saved"
    route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" "missing $file"
    printf 'changed\n' > "$path"
    route 2272360 0 1 "$dow" '2272360|-' "$builtin" "stale $file"
    mv "$path.saved" "$path"
  done
  for path in "$support/variants" "$shared" "$wine/x86_64-unix" "$wine/x86_64-unix/wine" \
    "$bridge" "$bridge/x86_64-windows" "$bridge/x86_64-unix/lsteamclient.so" "$wine/i386-windows/ntdll.dll" \
    "$wine/i386-windows/lsteamclient.dll" "$wine/x86_64-windows/dxgi.dll"; do
    mv "$path" "$path.saved"
    ln -s "$path.saved" "$path"
    route 2272360 0 1 "$dow" '2272360|-' "$builtin" "linked ${path##*/}"
    unlink "$path"
    mv "$path.saved" "$path"
  done
  for file in "$wine/x86_64-unix/winemac.so" "$wine/x86_64-unix/winemetal.so" \
    "$wine/x86_64-windows/"d3d*.dll "$wine/x86_64-windows/dxgi.dll" "$wine/x86_64-windows/winemetal.dll"; do
    mv "$file" "$file.saved"
    printf 'bad\n' > "$file"
    official_route isotope-proton "$unseen" "$stock" "$plain"
    route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" "corrupt ${file##*/}"
    mv "$file.saved" "$file"
  done
  mv "$wine/x86_64-unix/lsteamclient.so" "$work/bridge.saved"
  : > "$work/log"
  official_route isotope-proton "$unseen" "$stock" "$plain"
  ok 'missing shared runtime explains stock fallback' "$(grep -Fc 'shared DXMT unavailable' "$work/log")" 1
  route 2272360 0 1 "$dow" '2272360|-' "$builtin" 'missing bridge'
  mv "$dow" "$dow.saved"
  route 2272360 0 1 "$stock" '-|-' ';d3d11=n' 'missing bridge without legacy'
  mv "$dow.saved" "$dow"
  mv "$work/bridge.saved" "$wine/x86_64-unix/lsteamclient.so"
  chmod -x "$wine/x86_64-unix/wine"
  route 816090 0 1 "$dw" '816090|xaudio2_7:native-then-builtin' "$builtin$audio" 'non-executable loader'
  chmod +x "$wine/x86_64-unix/wine"
}
check_shared
for id in 816090 2272360; do
  route "$id" 1 0 "$stock" '-|-' ';dxgi=n' stock
  route "$id" 1 1 "$stock" '-|-' ';dxgi=n' conflict
  route "$id" 0 0 "$stock" '-|-' '' disabled
  route "$id" 1 1 "$stock" '-|-' ';dxgi=n' 'secondary conflict' "$build" "$secondary/$id"
  for bad in "relative/steamapps/compatdata/$id" "$work/compatdata/$id" "$secondary/${id}0" "$secondary/$id/pfx" "$secondary/$id//"; do
    route "$id" 0 1 "$stock" '-|-' ';d3d11=n' "invalid $bad" "$build" "$bad"
  done
done
route 8160900 0 1 "$stock" '-|-' ';d3d11=n' unrelated
route 816090 0 1 "$support/runners/crossover-winehq-staging-11.17/CrossOver" '-|-' ';d3d11=n' 'other build' winehq-staging-11.17
mv "$work/dxvk" "$work/unavailable"
check_renderers 'both with missing DXVK' 1 1 'shipped|absent' '' ''

reset
conf 10-long.conf <<EOF
key = NOTPROTON_LONG
label = Long
on = 0123456789012345678901234567890123
overrides = long=n
EOF
conf 20-five.conf <<EOF
key = NOTPROTON_FIVE
label = Five
requires = m1
requires = m2
requires = m3
requires = m4
requires = $work/lib/feat.dylib
overrides = five=n
EOF
{ printf 'key = NOTPROTON_LINE\nlabel = Line\noverrides = line=n\n# '
  head -c 2100 /dev/zero | tr '\0' x; echo; } > "$feats/30-line.conf"
out=$(run NOTPROTON_LONG=0123456789012345678901234567890123 NOTPROTON_FIVE=1 NOTPROTON_LINE=1)
ok "long lines, long values and a fifth requires are refused" "$(line "$out" 1)" "steamclient=n;lsteamclient=b"

reset
conf B.conf <<EOF
key = NOTPROTON_ORDER
label = Upper
overrides = upper=n
EOF
conf a.conf <<EOF
key = NOTPROTON_ORDER
label = Lower
overrides = lower=n
EOF
out=$(run LANG=en_US.UTF-8 NOTPROTON_ORDER=1)
ok "files sort by byte, as in webpatch.c" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;upper=n"

reset
mkdir -p "$work/co:lon"
printf 'dylib\n' > "$work/co:lon/feat.dylib"
conf 10-colon.conf <<EOF
key = NOTPROTON_COLON
label = Colon
requires = $work/co:lon/feat.dylib
inject = 1
EOF
out=$(run NOTPROTON_COLON=1)
ok "a dylib path with a colon is not loaded" "$(line "$out" 2)" ""

reset
conf 10-reserved.conf <<EOF
key = NOTPROTON_RES
label = Reserved
env = NOTPROTON_FEATURE_DYLIBS=/evil.dylib
env = WINEPREFIX=/elsewhere
env = DXVK_HUD=1
EOF
out=$(run NOTPROTON_RES=1)
ok "env cannot replace what the launcher sets" "$(line "$out" 3)|$(line "$out" 4)" "DXVK_HUD=1|"

reset
mkdir -p "$sys32/dxgi.dll"
conf 10-dir.conf <<EOF
key = NOTPROTON_DIR
label = Dir
stage = $work/stage
EOF
run NOTPROTON_DIR=1 > /dev/null
ok "staging skips a directory in the way" "$(find "$sys32/dxgi.dll" -type f | wc -l | tr -d ' ')|$(cat "$sys32/d3d11.dll")" "0|ours"
rmdir "$sys32/dxgi.dll"

feat_loop=$(sed -n '/^while IFS= read -r np_feat_env; do$/,/^NP_FEAT_ENVS$/p' "$SRC")
feat_at=$(grep -n '^while IFS= read -r np_feat_env; do$' "$SRC" | cut -d: -f1)
# shellcheck disable=SC2016 # Match the literal $(env.
forward_at=$(grep -n '^for name in $(env ' "$SRC" | cut -d: -f1)
ok "plugin env is prepended before the forwarded settings" "$([ "$feat_at" -lt "$forward_at" ] && echo yes)" "yes"
# shellcheck disable=SC2016 # expanded by the inner shell
args=$(np_feat_envs='LATER=2
GOOD=a b
' sh -c 'f=$1; set -- --args game; eval "$f"; printf "[%s]" "$@"' sh "$feat_loop" 2>&1 || true)
ok "plugin env reaches open in order" "$args" "[--env][GOOD=a b][--env][LATER=2][--args][game]"

# shellcheck disable=SC2016 # Match the literal heredoc.
launcher=$(sed -n '/^cat > "\$loader_macos\/launcher" <<LAUNCHER$/,/^LAUNCHER$/p' "$SRC")
inject=$(loader_macos="$work" WINELOADER=x loader_root="$work" HOME="$work" \
  sh -c 'eval "$1"; sed -n "/^shim=/,/NOTPROTON_GAME_CWD/p" "$loader_macos/launcher"' sh "$launcher")
mkdir -p "$work/Library/Application Support/notproton"
: > "$work/Library/Application Support/notproton/overlay-shim.dylib"
# shellcheck disable=SC2016 # expanded by the inner shell
dyld=$(env -i HOME="$work" STEAM_DYLD_INSERT_LIBRARIES=/o.dylib NOTPROTON_FEATURE_DYLIBS=/f.dylib \
  sh -c 'eval "$1"; printf "%s|%s" "$DYLD_INSERT_LIBRARIES" "${NOTPROTON_OVERLAY_SHIM:+shim}"' sh "$inject")
ok "plugin dylibs load after the overlay" "$dyld" \
  "$work/Library/Application Support/notproton/overlay-shim.dylib:/o.dylib:/f.dylib|shim"
# shellcheck disable=SC2016 # expanded by the inner shell
dyld=$(env -i HOME="$work" NOTPROTON_FEATURE_DYLIBS=/f.dylib \
  sh -c 'eval "$1"; printf "%s|%s" "$DYLD_INSERT_LIBRARIES" "${NOTPROTON_OVERLAY_SHIM:+shim}"' sh "$inject")
ok "plugin dylibs load without the overlay shim" "$dyld" "/f.dylib|"

# Exercise the generated plugin block only, not a Steam or Wine launch.
reset
awk -v dir="$feats" 'BEGIN {
  for (i = 513; i > 0; i--) {
    file = sprintf("%s/%03d.conf", dir, i)
    printf "key = NOTPROTON_CAP_%03d\nlabel = Row\noverrides = row%d=n\n", i, i > file
    close(file)
  }
}'
: > "$work/log"
out=$(run NOTPROTON_CAP_032=1 NOTPROTON_CAP_033=1 NOTPROTON_CAP_512=1 NOTPROTON_CAP_513=1)
ok "sorted plugins 32, 33 and 512 apply; 513 excluded" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b;row32=n;row33=n;row512=n"
ok "only plugin 513 exceeds the limit" "$(grep -c 'over the 512 plugin limit' "$work/log" || :)" 1

# Graphics-backend filtering: matching, excluded, dependents, unrestricted,
# invalid and duplicate backend names, and the skip diagnostic.
reset
conf 60-be.conf <<EOF
key = NOTPROTON_BE
label = Backend
section = dev
on = 1
stage = $work/stage
overrides = d3d11=n
graphics_backends = dxmt
EOF
conf 61-dep.conf <<EOF
key = NOTPROTON_BED
label = BackendDep
section = dev
on = 1
overrides = dxgi=n
depends = NOTPROTON_BE
EOF
: > "$work/log"
out=$(run CX_GRAPHICS_BACKEND=dxmt NOTPROTON_BE=1 NOTPROTON_BED=1)
ok "matching backend applies the plugin" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b;d3d11=n;dxgi=n"
: > "$work/log"
out=$(run CX_GRAPHICS_BACKEND=dxvk NOTPROTON_BE=1 NOTPROTON_BED=1)
ok "excluded backend skips the plugin and its dependent" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b"
ok "the skip diagnostic names the backend" \
  "$(grep -c "is skipped as it isn't for the dxvk graphics backend" "$work/log" || :)" 1
out=$(run NOTPROTON_DXMT=1 NOTPROTON_BE=1 NOTPROTON_BED=1)
ok "WineHQ DXMT enables matching plugins" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;d3d11=n;dxgi=n"
restore
out=$(run NOTPROTON_DXMT=1 NOTPROTON_DXVK=1 NOTPROTON_BE=1 NOTPROTON_BED=1)
ok "WineHQ DXVK wins conflicting switches" "$(line "$out" 1)" "steamclient=n;lsteamclient=b"
ok "excluded backend leaves staged destination untouched" "$(cat "$sys32/d3d11.dll")" shipped
conf 62-free.conf <<EOF
key = NOTPROTON_FREE
label = Unrestricted
section = dev
on = 1
overrides = version=n
EOF
: > "$work/log"
out=$(run CX_GRAPHICS_BACKEND=dxvk NOTPROTON_FREE=1)
ok "a plugin without graphics_backends applies anywhere" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b;version=n"
conf 63-bad.conf <<EOF
key = NOTPROTON_BAD
label = BadBackend
section = dev
on = 1
overrides = bad=n
graphics_backends = dxmt dxmt
EOF
: > "$work/log"
out=$(run CX_GRAPHICS_BACKEND=dxmt NOTPROTON_BAD=1)
ok "a duplicate backend name is refused" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b"
conf 64-bad2.conf <<EOF
key = NOTPROTON_BAD2
label = UnknownBackend
section = dev
on = 1
overrides = bad2=n
graphics_backends = dxmt moltenvk
EOF
: > "$work/log"
out=$(run CX_GRAPHICS_BACKEND=dxmt NOTPROTON_BAD2=1)
ok "an unknown backend name is refused" "$(line "$out" 1)" \
  "steamclient=n;lsteamclient=b"

reset
name64=$(awk 'BEGIN { for (i=0;i<32;i++) printf "é" }')
for tag in VALID LONG EMPTY CTRL DEL REPEAT; do
  case "$tag" in
    VALID) val=$name64 ;;
    LONG) val=${name64}a ;;
    EMPTY) val=' ' ;;
    CTRL) val=$(printf 'a\001b') ;;
    DEL) val=$(printf 'a\177b') ;;
    REPEAT) val=$(printf 'First\nname=Second') ;;
  esac
  printf 'key=NOTPROTON_%s\nlabel=Example\nname=%s\noverrides=%s=n\n' "$tag" "$val" "$tag" > "$feats/$tag.conf"
done
out=$(run NOTPROTON_VALID=1 NOTPROTON_LONG=1 NOTPROTON_EMPTY=1 NOTPROTON_CTRL=1 NOTPROTON_DEL=1 NOTPROTON_REPEAT=1)
ok "only the valid 64-byte plugin name stages" "$(line "$out" 1)" "steamclient=n;lsteamclient=b;VALID=n"

reset
mkdir -p "$work/a-stage" "$work/b-stage"
printf 'A\n' > "$work/a-stage/helper.dll"
printf 'extra\n' > "$work/a-stage/extra.dll"
printf 'B\n' > "$work/b-stage/HELPER.dll"
printf 'original\n' > "$work/original"
printf 'edited\n' > "$work/edited"
conf 70-a.conf <<EOF
key=NOTPROTON_CA
label=CleanupA
stage=$work/a-stage
EOF
conf 71-b.conf <<EOF
key=NOTPROTON_CB
label=CleanupB
stage=$work/b-stage
EOF
cleanup_prefix() {
  cpfx="$work/cleanup-$1"
  cdir="$cpfx/drive_c/windows/system32"
  mkdir -p "$cdir"
  cp "$work/original" "$cdir/helper.dll"
}
play() { run WINEPREFIX="$cpfx" verb=waitforexitandrun "$@" >/dev/null; }
same_bytes() { ok "$1" "$(cmp -s "$2" "$3" && echo same || echo different)" same; }
cleanup_prefix off
play NOTPROTON_CA=1
same_bytes 'plugin replaces original' "$work/a-stage/helper.dll" "$cdir/helper.dll"
same_bytes 'plugin adds file' "$work/a-stage/extra.dll" "$cdir/extra.dll"
run WINEPREFIX="$cpfx" verb=run >/dev/null
same_bytes 'non-game operation does not clean' "$work/a-stage/helper.dll" "$cdir/helper.dll"
play
same_bytes 'off restores original' "$work/original" "$cdir/helper.dll"
ok 'off removes plugin-only file' "$([ -e "$cdir/extra.dll" ] && echo present || echo gone)" gone
cleanup_prefix switch
play NOTPROTON_CA=1
play NOTPROTON_CB=1
same_bytes 'case-folded switch installs B' "$work/b-stage/HELPER.dll" "$cdir/helper.dll"
ok 'one case-folded destination' "$(find "$cdir" -iname helper.dll | wc -l | tr -d ' ')" 1
play
same_bytes 'A to B to off restores original' "$work/original" "$cdir/helper.dll"
cleanup_prefix edit
play NOTPROTON_CA=1
cp "$work/edited" "$cdir/helper.dll"
play
same_bytes 'off preserves external changes' "$work/edited" "$cdir/helper.dll"
cleanup_prefix blocked
printf 'blocker\n' > "$cpfx/.notproton-staged"
if play NOTPROTON_CA=1; then ok 'blocked state cancels staging' continued cancelled; fi
same_bytes 'blocked backup prevents replacement' "$work/original" "$cdir/helper.dll"
cleanup_prefix missing
play NOTPROTON_CA=1
rm "$cdir/helper.dll"
play
same_bytes 'removed staged DLL recovers original' "$work/original" "$cdir/helper.dll"
cleanup_prefix linked
ln -s "$work/a-stage" "$cpfx/.notproton-staged"
if play NOTPROTON_CA=1; then ok 'linked state refused' continued cancelled; fi
same_bytes 'linked state leaves destination alone' "$work/original" "$cdir/helper.dll"
cleanup_prefix builtin
mkdir -p "$work/x86_64-windows"
printf '%064dWine builtin DLLold' 0 > "$cdir/helper.dll"
printf 'runner version\n' > "$work/x86_64-windows/helper.dll"
play NOTPROTON_CA=1
play wine_unix="$work/x86_64-unix"
same_bytes 'current runner replaces stale Wine builtin' "$work/x86_64-windows/helper.dll" "$cdir/helper.dll"

conf 74-target.conf <<EOF
key=NOTPROTON_TARGET
label=Target
overrides=target=n
apps=816090
EOF
conf 75-child.conf <<EOF
key=NOTPROTON_CHILD
label=Child
depends=NOTPROTON_TARGET
overrides=child=n
EOF
check_target() {
  out=$(run app_id="$1" NOTPROTON_TARGET=1 NOTPROTON_CHILD=1)
  ok "$2" "$(line "$out" 1)" "steamclient=n;lsteamclient=b$3"
}
check_target 816090 'target and dependent enabled' ';target=n;child=n'
check_target 81609 'nonmatching AppID excludes enabled chain' ''
check_target '' 'missing AppID excludes enabled chain' ''
awk 'BEGIN { for (i=1;i<=126;i++) print "apps=" i; print "apps=4294967295" }' >> "$feats/74-target.conf"
check_target 4294967295 '128th target matches' ';target=n;child=n'
printf 'apps=127\n' >> "$feats/74-target.conf"
check_target 816090 '129th target rejects matching plugin' ''
for id in '' 0 01 -1 1.0 '1 2' 4294967296; do
  printf 'key=NOTPROTON_TARGET\nlabel=Target\noverrides=target=n\napps=816090\napps=%s\n' "$id" > "$feats/74-target.conf"
  check_target 816090 "invalid target [$id] refuses matching plugin" ''
done
rm "$feats/74-target.conf" "$feats/75-child.conf"
# Never silently widen a process restriction to the entire game.
conf 76-scope.conf <<EOF
key=NOTPROTON_SCOPE
label=Scoped
overrides=scoped=n
EOF
scope_check() {
  out=$(run NOTPROTON_SCOPE=1)
  ok "$1" "$(line "$out" 1)" "steamclient=n;lsteamclient=b$2"
}
scope_check 'ordinary unrestricted control applies' ';scoped=n'
printf 'processes=My Game.exe\n' >> "$feats/76-scope.conf"
scope_check 'unsupported process restriction cannot apply globally' ''
printf 'key=NOTPROTON_SCOPE\nlabel=Scoped\noverrides=scoped=n\nprocesses=\n' > "$feats/76-scope.conf"
scope_check 'empty process restriction cannot apply globally' ''
rm "$feats/76-scope.conf"
cleanup_prefix handoff
printf 'plugin\n' > "$work/a-stage/d3d11.dll"
cp "$work/original" "$cdir/d3d11.dll"
conf 72-render.conf <<EOF
key=NOTPROTON_DXMT
label=Renderer
stage=$work/stage
EOF
play NOTPROTON_CA=1
same_bytes 'plugin owns inactive renderer slot' "$work/a-stage/d3d11.dll" "$cdir/d3d11.dll"
play NOTPROTON_CA=1 NOTPROTON_DXMT=1
same_bytes 'active renderer takes priority' "$work/stage/d3d11.dll" "$cdir/d3d11.dll"
play NOTPROTON_CA=1
same_bytes 'renderer releases slot to plugin' "$work/a-stage/d3d11.dll" "$cdir/d3d11.dll"
play
same_bytes 'handoff restores original' "$work/original" "$cdir/d3d11.dll"
cleanup_prefix interrupted
play NOTPROTON_CB=1
cp "$work/b-stage/HELPER.dll" "$work/prior"
printf 'updated\n' > "$work/b-stage/HELPER.dll"
# Receipts remain writable but system32 cannot publish the new version.
chmod 555 "$cdir"
if play NOTPROTON_CB=1; then ok 'unwritable destination refuses update' continued refused; fi
chmod 755 "$cdir"
same_bytes 'failed switch leaves prior DLL intact' "$work/prior" "$cdir/helper.dll"
play
same_bytes 'off after interrupted switch restores original' "$work/original" "$cdir/helper.dll"
cleanup_prefix completed
play NOTPROTON_CA=1
play NOTPROTON_CB=1
cp "$work/a-stage/helper.dll" "$cdir/helper.dll"
play
same_bytes 'completed switch relinquishes old version' "$work/a-stage/helper.dll" "$cdir/helper.dll"
cleanup_prefix corrupt
play NOTPROTON_CB=1
for receipt in "$cpfx"/.notproton-staged/isotope-v1/*.receipt; do printf 'damaged\n' > "$receipt"; done
if play; then ok 'bad receipt refuses cleanup' continued refused; fi
same_bytes 'bad receipt cannot replace staged DLL' "$work/b-stage/HELPER.dll" "$cdir/helper.dll"

[ "$fail" -eq 0 ] || exit 1
echo "==> featstagecheck: plugins stage into the prefix and extend the overrides"
