#!/bin/sh
# shellcheck disable=SC2016,SC2034,SC2154
set -e
SRC="${1:-$(dirname "$0")/../feats/compat_run.sh}"
[ -f "$SRC" ] || { echo "launchercheck: $SRC not present, skipped"; exit 0; }

funcs=$(sed -n '/^bundle_listing() {$/,/^install_bundle$/p' "$SRC" | sed '$d')
name_lines=$(sed -n '/^bundle_name=\$(printf/,/^\[ -n "\$bundle_name" \] || bundle_name=/p' "$SRC")
launcher_body=$(sed -n '/^cat > "\$loader_macos\/launcher" <<LAUNCHER$/,/^LAUNCHER$/p' "$SRC" | sed 1d)
loader_line=$(grep -A1 '^if \[ -x "\$loader_macos/wine" \]; then$' "$SRC" | sed -n 2p)
[ -n "$funcs" ] || { echo "FAIL: bundle functions not found"; exit 1; }
[ -n "$name_lines" ] || { echo "FAIL: bundle name lines not found"; exit 1; }
[ -n "$launcher_body" ] || { echo "FAIL: launcher script not found"; exit 1; }
eval "$funcs"

fails=0
ok() { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n         want [%s]\n         got  [%s]\n' "$1" "$2" "$3"; fails=$((fails + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/isotope-launch.XXXXXXXX")
T=$(cd -P "$T" && pwd -P)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/runner"
printf 'a' > "$T/runner/a.so"
printf 'b' > "$T/runner/b.so"
log="$T/cloud.log"

stage() {
  loader_app="$loader_root/$1.app"
  loader_work=$(mktemp -d "$loader_root/.build.XXXXXX")
  loader_stage="$loader_work/new/$1.app"
  mkdir -p "$loader_stage/Contents/MacOS" "$loader_stage/Contents/Resources"
  printf '%s' "${2:-plist}" > "$loader_stage/Contents/Info.plist"
  printf 'icon' > "$loader_stage/Contents/Resources/game.icns"
  ln -sfn "$T/runner/${3:-a.so}" "$loader_stage/Contents/MacOS/x.so"
  printf '#!/bin/sh\n' > "$loader_stage/Contents/MacOS/launcher"
  chmod "${4:-755}" "$loader_stage/Contents/MacOS/launcher"
  : > "$log"
}
build() {
  stage "$@"
  install_bundle
}
apps() { (cd "$loader_root" && for b in *.app; do [ -e "$b" ] && printf '%s|' "$b"; done; true); }
plist_inode() { stat -f %i "$loader_app/Contents/Info.plist"; }
leftover() { (cd "$loader_root" && n=0 && for b in .build.*; do [ -e "$b" ] && n=$((n + 1)); done; echo "$n"); }

echo '== Steam AutoCloud profile handoff =='
(
  cloud_body=$(sed -n '/^np_cloud_sync() {$/,/^} # end cloud sync$/p' "$SRC")
  [ -n "$cloud_body" ] || { echo 'FAIL missing cloud sync'; exit 1; }
  eval "$cloud_body"
  dialog=$(sed -n '/^np_profile_dialog() {$/,/^}$/p' "$SRC")
  [ -n "$dialog" ] || { echo 'FAIL: missing gated profile dialog'; exit 1; }
  eval "$dialog"
  # shellcheck disable=SC2329 # called from the extracted np_profile_dialog
  osascript() { printf '%s\n' "$@" > "$T/dialog-args"; cat >"$T/dialog-source"; echo 'Local copy'; }
  verb=run
  if np_profile_dialog cloud 9001 a.sav; then exit 1; fi
  test ! -e "$T/dialog-args"
  verb=waitforexitandrun
  test "$(np_profile_dialog cloud 9001 'a b.sav')" = 'Local copy'
  test "$(cat "$T/dialog-args")" = "$(printf '%s\n' - cloud 9001 'a b.sav')"
  grep -F 'buttons {"Cancel", "Cloud copy", "Local copy"} default button "Cancel" cancel button "Cancel"' "$T/dialog-source" >/dev/null || { echo 'FAIL conflict buttons'; exit 1; }
  grep -F 'Which copy would you like to keep?' "$T/dialog-source" >/dev/null || { echo 'FAIL friendly question'; exit 1; }
  grep -F 'buttons {"Cancel", "Steam copy", "Local copy"} default button "Cancel" cancel button "Cancel"' "$T/dialog-source" >/dev/null || { echo 'FAIL unverified buttons'; exit 1; }
  grep -F 'back up both copies, then replace the other copy with the one you choose. Steam may upload' "$T/dialog-source" >/dev/null || { echo 'FAIL conflict consequences'; exit 1; }
  game_name='Test: A & B'
  ok 'evaluator cannot prompt; game pass passes names as data'

  client_root="$T/Cloud Steam"; app_id=9001; export SteamUser=fixture
  WINEPREFIX="$T/steamapps/compatdata/$app_id/pfx"
  account="$client_root/userdata/123/$app_id"
  mkdir -p "$client_root/config" "$account/ac/WinAppDataLocal/Game" "$WINEPREFIX/drive_c/users"
  printf '"users"\n{\n"76561197960265851"\n{\n"AccountName" "fixture"\n}\n}\n' > "$client_root/config/loginusers.vdf"
  localroot="$WINEPREFIX/drive_c/users/$(id -un)/AppData/Local/Game"
  syncroot="$WINEPREFIX/drive_c/users/steamuser/AppData/Local/Game"
  mkdir -p "$localroot" "$syncroot"
  printf '"Local AppData"="C:\\\\users\\\\%s\\\\AppData\\\\Local"\n' "$(id -un)" > "$WINEPREFIX/user.reg"
  printf old > "$account/ac/WinAppDataLocal/Game/a.sav"
  sha=$(shasum "$account/ac/WinAppDataLocal/Game/a.sav" | awk '{print $1}')
  meta() { printf '"9001"\n{\n"%s"\n{\n"root" "%s"\n"size" "%s"\n"sha" "%s"\n"syncstate" "1"\n"persiststate" "0"\n}\n}\n' "$1" "${2:-3}" "${3:-3}" "$sha" > "$account/remotecache.vdf"; }
  meta Game/a.sav
  snap=$(np_cloud_sync prepare)
  test -n "$snap" && test "$(cat "$localroot/a.sav")" = old || exit 1
  cmp "$localroot/a.sav" "$syncroot/a.sav"
  printf new > "$localroot/a.sav"
  np_cloud_sync finish "$snap"
  test "$(cat "$syncroot/a.sav")" = new
  test "$(cat "$account/ac/WinAppDataLocal/Game/a.sav")" = old
  ok 'missing save restored and game writes mirrored before exit without touching Steam cache'
  snap=$(np_cloud_sync prepare)
  printf alt > "$syncroot/a.sav"
  if np_cloud_sync finish "$snap"; then exit 1; fi
  review=$(np_cloud_sync prepare)
  case "$review" in review:*:steam:"Test: A & B"*"Game Progress"*"a.sav"*"Your local save differs"*"Local copy"*"Steam copy"*"sync not verified"*) ;; *) echo "FAIL unverified copy presented as Cloud"; exit 1 ;; esac
  case "$review" in *'Cloud copy'*|*'your Steam Cloud save'*) echo 'FAIL unverified provenance'; exit 1 ;; esac
  test "$(cat "$localroot/a.sav")" = new && test "$(cat "$syncroot/a.sav")" = alt || exit 1
  ok 'concurrent change and conflict held for review'
  (
    meta Game/Input.ini
    printf abcd > "$localroot/Input.ini"; printf old > "$syncroot/Input.ini"
    touch -t 202501021200 "$syncroot/Input.ini"; touch -t 202501031300 "$localroot/Input.ini"
    msg=$(np_cloud_sync prepare)
    case "$msg" in review:*:"Test: A & B"*"Control Settings"*Input.ini*"Your local settings differ"*"Saved on this Mac"*"2025-01-03 13:00:00"*"4 bytes"*Newer*"Last synced with Steam Cloud"*"2025-01-02 12:00:00"*"3 bytes") ;; *) echo 'FAIL controls metadata'; exit 1 ;; esac
    token=${msg#review:}; token=${token%%:*}
    touch -t 202501041300 "$syncroot/Input.ini"
    if np_cloud_sync prepare "$token" w; then exit 1; fi
    case "$(np_cloud_sync prepare)" in *"Cloud copy"*"3 bytes"*Newer) ;; *) exit 1 ;; esac
    touch -r "$localroot/Input.ini" "$syncroot/Input.ini"
    case "$(np_cloud_sync prepare)" in *Newer*) exit 1 ;; esac
    meta Game/Input.ini 3 4
    case "$(np_cloud_sync prepare)" in review:*:steam:*"Steam sync folder (sync not verified)"*) ;; *) echo 'FAIL size mismatch reported as verified'; exit 1 ;; esac
    meta Game/Input.ini
    printf alt > "$syncroot/Input.ini"
    case "$(np_cloud_sync prepare)" in *"Steam sync folder (sync not verified)"*) ;; *) exit 1 ;; esac
    meta Game/other.dat
    printf old > "$syncroot/other.dat"; head -c 12500 /dev/zero > "$localroot/other.dat"
    case "$(np_cloud_sync prepare)" in *"Game File"*other.dat*"Your local file differs"*"12.5 KB"*) ;; *) exit 1 ;; esac
    meta Game/a.sav
    ok 'controls dates, sizes, both newer labels, ties and stale display refusal'
  )
  eval "$(sed -n '/^np_cloud_prepare() {$/,/^} # end cloud prepare$/p' "$SRC")"
  # Exercise the production selector all the way to the stubbed OS boundary.
  (
    eval "$(sed -n '/^np_cloud_decision() {$/,/^}$/p' "$SRC")"
    np_cloud_prepare
    test "$(sed -n '2p' "$T/dialog-args")" = steam
    grep -F 'Steam copy' "$T/dialog-args" >/dev/null
    test "$(cat "$syncroot/a.sav")" = new
    printf old > "$syncroot/a.sav"
    np_cloud_prepare
    test "$(sed -n '2p' "$T/dialog-args")" = cloud
    grep -F 'Cloud copy' "$T/dialog-args" >/dev/null
    test "$(cat "$syncroot/a.sav")" = new
    printf alt > "$syncroot/a.sav"
  )
  # shellcheck disable=SC2329 # called from the extracted np_cloud_prepare
  np_cloud_decision() {
    if [ "$fixture_choice" = stale ]; then
      printf rev > "$localroot/a.sav"; echo 'Steam copy'
    else
      printf '%s\n' "$fixture_choice"
    fi
  }
  fixture_choice=Cancel
  if np_cloud_prepare; then exit 1; fi
  test "$(cat "$localroot/a.sav")" = new
  fixture_choice='Local copy'
  np_cloud_prepare
  test "$(cat "$syncroot/a.sav")" = new
  printf alt > "$syncroot/a.sav"
  fixture_choice=stale
  : > "$log"
  if np_cloud_prepare; then exit 1; fi
  grep -F 'Cloud review changed' "$log" >/dev/null
  test "$(cat "$localroot/a.sav")" = rev
  fixture_choice='Cloud copy'
  if np_cloud_prepare; then echo 'FAIL wrong button accepted for unverified Steam file'; exit 1; fi
  test "$(cat "$localroot/a.sav")" = rev
  fixture_choice='Steam copy'
  np_cloud_prepare
  test "$(cat "$localroot/a.sav")" = alt
  printf old > "$syncroot/a.sav"
  if np_cloud_prepare; then echo 'FAIL wrong button accepted for verified Cloud file'; exit 1; fi
  test "$(cat "$localroot/a.sav")" = alt
  fixture_choice='Cloud copy'
  np_cloud_prepare
  test "$(cat "$localroot/a.sav")" = old
  printf alt > "$syncroot/a.sav"; printf alt > "$localroot/a.sav"
  ok 'cancel, verified Cloud and unverified Steam choices, stale review rejection'
  printf '"accountid" "999"\n' > "$syncroot/steam_autocloud.vdf"
  if np_cloud_sync prepare; then exit 1; fi
  printf '"accountid" "123"\n' > "$syncroot/steam_autocloud.vdf"
  test -n "$(np_cloud_sync prepare)"
  ok 'foreign account marker refused'
  (
    export ISOTOPE_CLOUD_LAYOUT=split
    external="$client_root/steamapps/compatdata/$app_id/pfx/drive_c/users/steamuser/AppData/Local/Game"
    mkdir -p "$external"
    mv "$account/ac" "$account/held"
    mv "$syncroot" "$syncroot-held"
    printf old > "$external/a.sav"
    cp "$syncroot-held/steam_autocloud.vdf" "$external/steam_autocloud.vdf"
    review=$(np_cloud_sync prepare) || { cat "$log"; exit 1; }
    case "$review" in review:*:"Test: A & B"*"Game Progress"*"a.sav"*"Your local save differs"*"Local copy"*"Cloud copy"*) ;; *) exit 1 ;; esac
    test ! -e "$syncroot" && test "$(cat "$external/a.sav")" = old || exit 1
    fixture_choice='Local copy'
    np_cloud_prepare
    cmp "$external/a.sav" "$localroot/a.sav"
    printf end > "$localroot/a.sav"
    np_cloud_sync finish "$cloud_snapshot"
    cmp "$external/a.sav" "$localroot/a.sav"
    test ! -e "$syncroot"
    mv "$external/steam_autocloud.vdf" "$external/held"
    if np_cloud_sync prepare; then exit 1; fi
    mv "$external/held" "$external/steam_autocloud.vdf"
    mv "$external" "$external-held"; ln -s "$external-held" "$external"
    if np_cloud_sync prepare; then exit 1; fi
    printf alt > "$localroot/a.sav"
    mv "$account/held" "$account/ac"; mv "$syncroot-held" "$syncroot"
    ok 'split Steam library and game prefix: conflict, exit mirror, marker and link guards'
  )
  for pair in '2:Documents' '4:AppData/Roaming' '9:Saved Games' '12:AppData/LocalLow'; do
    sub=${pair#*:}; key=${pair%%:*}
    win=$(printf '%s' "$sub" | sed 's|/|\\\\|g')
    printf '"folder"="C:\\\\users\\\\%s\\\\%s"\n' "$(id -un)" "$win" >> "$WINEPREFIX/user.reg"
    syncfile="$WINEPREFIX/drive_c/users/steamuser/$sub/Game/a.sav"
    mkdir -p "${syncfile%/*}"; printf old > "$syncfile"
    meta Game/a.sav "$key"
    test -n "$(np_cloud_sync prepare)"
    cmp "$syncfile" "$WINEPREFIX/drive_c/users/$(id -un)/$sub/Game/a.sav"
    if [ "$key" = 2 ]; then (
      # Substitute only the OS account home in this disposable launcher.
      export FIXTURE_HOME="$T/fixture home"
      eval "$(printf '%s\n' "$cloud_body" | sed 's/(getpwuid(\$<))\[7\]/$ENV{FIXTURE_HOME}/g')"
      docs="$WINEPREFIX/drive_c/users/$(id -un)/Documents"
      mkdir "$FIXTURE_HOME"; mv "$docs" "$FIXTURE_HOME/Documents"
      ln -s "$FIXTURE_HOME/Documents" "$docs"
      rm "$FIXTURE_HOME/Documents/Game/a.sav"
      printf '"accountid" "123"\n' > "${syncfile%/*}/steam_autocloud.vdf"
      mv "${syncfile%/*}/steam_autocloud.vdf" "$T/docs-marker"
      if np_cloud_sync prepare; then exit 1; fi
      mv "$T/docs-marker" "${syncfile%/*}/steam_autocloud.vdf"
      marker="${syncfile%/*}/steam_autocloud.vdf"
      printf '// "accountid" "123"\n"accountid" "invalid"\n' > "$marker"
      if np_cloud_sync prepare; then echo 'FAIL commented account marker'; exit 1; fi
      test ! -e "$FIXTURE_HOME/Documents/Game/a.sav"
      printf '"accountid" "123"\n"AccountID" "invalid"\n' > "$marker"
      if np_cloud_sync prepare; then echo 'FAIL ambiguous account marker'; exit 1; fi
      test ! -e "$FIXTURE_HOME/Documents/Game/a.sav"
      printf '"steam_autocloud.vdf"\r\n{\r\n\t"accountid"\t"123"\r\n}\r\n' > "$marker"
      printf bad > "$syncfile"
      if np_cloud_sync prepare; then exit 1; fi
      test ! -e "$FIXTURE_HOME/Documents/Game/a.sav"
      printf old > "$syncfile"
      snap=$(np_cloud_sync prepare) || { echo 'FAIL standard Wine Documents link'; exit 1; }
      test -n "$snap"; cmp "$syncfile" "$FIXTURE_HOME/Documents/Game/a.sav"
      printf new > "$FIXTURE_HOME/Documents/Game/a.sav"
      np_cloud_sync finish "$snap"; test "$(cat "$syncfile")" = new
      backup_root="${WINEPREFIX%/*}/isotope-save-backups"
      test "$(cat "$backup_root"/sync-*/"$(id -un)/Documents/Game/a.sav")" = new
      printf alt > "$FIXTURE_HOME/Documents/Game/a.sav"
      conflict=$(np_cloud_sync prepare)
      case "$conflict" in review:*'a.sav'*) ;; *) exit 1 ;; esac
      test "$(cat "$syncfile")" = new
      test "$(cat "$FIXTURE_HOME/Documents/Game/a.sav")" = alt
      # Prove the snapshot is current: only changing the link may fail it.
      printf new > "$FIXTURE_HOME/Documents/Game/a.sav"
      fresh=$(np_cloud_sync prepare); test "${#fresh}" = 64
      np_cloud_sync finish "$fresh"
      unlink "$docs"; ln -s "$FIXTURE_HOME" "$docs"
      : > "$log"
      if np_cloud_sync finish "$fresh"; then exit 1; fi
      grep -F 'Unverified Wine Documents directory' "$log" >/dev/null
      test "$(cat "$syncfile")" = new
      unlink "$docs"; ln -s "$FIXTURE_HOME/Documents" "$docs"
      (
        # A nested save slot in a standard Wine Documents link (e.g. Dark Souls).
        slot='Publisher/Game Name/12345/Save.sl2'
        cache="$WINEPREFIX/drive_c/users/steamuser/Documents/$slot"
        actual="$FIXTURE_HOME/Documents/$slot"
        mkdir -p "${cache%/*}"; printf old > "$cache"
        owner="${cache%/*}/steam_autocloud.vdf"
        cp "$marker" "$owner"
        meta "$slot" 2 4
        if np_cloud_sync prepare; then echo 'FAIL bad size'; exit 1; fi
        test ! -e "$actual"
        meta "$slot" 2
        snapshot=$(np_cloud_sync prepare); test "${#snapshot}" = 64
        cmp "$cache" "$actual"
        printf new > "$actual"
        printf '"accountid" "789"\n' > "$owner"
        if np_cloud_sync finish "$snapshot"; then echo 'FAIL changed owner'; exit 1; fi
        test "$(cat "$cache")" = old
        cp "$marker" "$owner"
        ln "$actual" "$T/other-slot"
        if np_cloud_sync finish "$snapshot"; then echo 'FAIL linked slot'; exit 1; fi
        unlink "$T/other-slot"
        conflict=$(np_cloud_sync prepare)
        case "$conflict" in review:*'Game Progress'*'Save.sl2'*) ;; *) echo 'FAIL slot description'; exit 1 ;; esac
        fixture_choice=Cancel
        if np_cloud_prepare; then exit 1; fi
        test "$(cat "$cache")" = old; test "$(cat "$actual")" = new
        np_cloud_sync finish "$snapshot"
        test "$(cat "$cache")" = new
        set -- "$backup_root"/sync-*/"steamuser/Documents/$slot"
        test "$#" = 2  # one before restore, one before the exit mirror
        test "$(cat "$1")" = old; test "$(cat "$2")" = old
        set -- "$backup_root"/sync-*/"$(id -un)/Documents/$slot"
        test "$#" = 1; test "$(cat "$1")" = new
        test "$(cat "${1%/"$(id -un)/Documents/$slot"}/steamuser/Documents/$slot")" = old
        ok 'nested progress: verified restore, ownership, cancellation, exit and both backups'
      )
      meta Game/a.sav 2
      mv "$FIXTURE_HOME/Documents/Game" "$FIXTURE_HOME/other"
      ln -s "$FIXTURE_HOME/other" "$FIXTURE_HOME/Documents/Game"
      if np_cloud_sync prepare; then exit 1; fi
      unlink "$docs"; ln -s "$FIXTURE_HOME/other" "$docs"
      if np_cloud_sync prepare; then exit 1; fi
      ok 'standard Documents bridge, mirrored writes and rejected redirects'
    ); fi
  done
  ok 'Documents, Roaming, Saved Games and LocalLow'
  meta ../escape
  if np_cloud_sync prepare; then exit 1; fi
  meta Game/a.sav
  mv "$localroot" "$localroot-held"; ln -s "$localroot-held" "$localroot"
  if np_cloud_sync prepare; then exit 1; fi
  test "$(cat "$localroot-held/a.sav")" = alt
  ok 'traversal and linked save directories refused'
)

echo "== final paths =="
case "$launcher_body" in *loader_stage*|*loader_contents*|*loader_macos*|*loader_work*) bad "launcher has no staging paths" "none" "staging path" ;; *) ok "launcher has no staging paths" ;; esac
is "WINELOADER points at the installed bundle" '  WINELOADER="$loader_app/Contents/MacOS/wine"' "$loader_line"

echo '== Game Mode executable identity =='
log="$T/log"
(
  loader_root="$T/game mode"
  mkdir -p "$loader_root"
  wine_unix="$T/runner"
  printf '#!/bin/sh\nexit 0\n' > "$wine_unix/wine"
  chmod +x "$wine_unix/wine"
  stage 'Game Mode'
  ln -s "$wine_unix/a.so" "$loader_stage/Contents/MacOS/a.so"
  ln -s "$wine_unix/b.so" "$loader_stage/Contents/MacOS/b.so"
  installed="$loader_app/Contents/MacOS/wine"
  ln "$wine_unix/wine" "$loader_stage/Contents/MacOS/wine"
  install_bundle
  [ "$installed" -ef "$wine_unix/wine" ] || exit 1
  staging=$(sed -n '/^# Invokes macOS Game Mode$/,/^fi$/p' "$SRC")
  [ -n "$staging" ] || exit 1
  for pass in migrate reuse; do
    before=$(plist_inode)
    stage 'Game Mode'
    loader_macos="$loader_stage/Contents/MacOS"
    WINELOADER="$wine_unix/wine"
    eval "$staging"
    [ "$WINELOADER" = "$installed" ] || exit 1
    install_bundle
    cmp "$installed" "$wine_unix/wine"
    if [ "$installed" -ef "$wine_unix/wine" ]; then
      echo 'FAIL: game executable still shares the runtime inode'; exit 1
    fi
    if [ "$pass" = reuse ]; then [ "$before" = "$(plist_inode)" ] || exit 1; fi
  done
  ok 'independent game loader, upgrades old hard link once and reuses copy'
)

echo "== bundle names =="
for pair in '.hack//G.U. Last Recode|hackG.U. Last Recode' '...|Steam Game' '//|Steam Game' 'Half-Life 2|Half-Life 2' 'a.b|a.b'; do
  game_name=${pair%%|*}
  eval "$name_lines"
  is "name [${pair%%|*}]" "${pair#*|}" "$bundle_name"
done

echo "== first launch =="
loader_root="$T/launchers"
mkdir -p "$loader_root"
build "Game"
is "bundle created" "Game.app|" "$(apps)"
is "logged as updated" "launcher bundle updated" "$(cat "$log")"
is "work folder removed" "0" "$(leftover)"

echo "== same content =="
before=$(plist_inode)
build "Game"
is "logged as unchanged" "launcher bundle unchanged" "$(cat "$log")"
is "bundle kept in place" "$before" "$(plist_inode)"
is "work folder removed" "0" "$(leftover)"

echo "== changes replace the bundle =="
build "Game" "plist2"
is "plist change" "launcher bundle updated" "$(cat "$log")"
is "new plist in place" "plist2" "$(cat "$loader_app/Contents/Info.plist")"
build "Game" "plist2" "b.so"
is "symlink target change" "launcher bundle updated" "$(cat "$log")"
is "new symlink in place" "$T/runner/b.so" "$(readlink "$loader_app/Contents/MacOS/x.so")"
build "Game" "plist2" "b.so" 644
is "mode change" "launcher bundle updated" "$(cat "$log")"
build "Game" "plist2" "b.so" 644
is "then unchanged" "launcher bundle unchanged" "$(cat "$log")"
rm "$loader_app/Contents/Resources/game.icns"
build "Game" "plist2" "b.so" 644
is "missing file" "launcher bundle updated" "$(cat "$log")"

echo "== renames =="
build "Other Name"
is "old name removed" "Other Name.app|" "$(apps)"
build "OTHER NAME"
is "case-only rename" "OTHER NAME.app|" "$(apps)"
is "case-only rename replaced" "launcher bundle updated" "$(cat "$log")"
build "OTHER NAME"
is "then unchanged" "launcher bundle unchanged" "$(cat "$log")"

echo "== stray bundles =="
mkdir -p "$loader_root/Stray.app"
build "OTHER NAME"
is "stray removed when unchanged" "OTHER NAME.app|" "$(apps)"
is "still unchanged" "launcher bundle unchanged" "$(cat "$log")"

mkdir -p "$loader_root/.Hidden.app"
build "OTHER NAME"
is "hidden stray removed when unchanged" "0" "$(find "$loader_root" -maxdepth 1 -name '.Hidden.app' | wc -l | tr -d ' ')"
mkdir -p "$loader_root/.Hidden.app"
build "OTHER NAME" "plist3"
is "hidden stray removed when updated" "0" "$(find "$loader_root" -maxdepth 1 -name '.Hidden.app' | wc -l | tr -d ' ')"
build "OTHER NAME"

echo "== awkward names =="
name='Sonic Adventure™ 2 [x]*? '
build "$name"
build "$name"
is "glob characters and trailing space" "launcher bundle unchanged" "$(cat "$log")"
is "only that bundle" "$name.app|" "$(apps)"

echo "== hardlink and copy compare equal =="
mkdir -p "$T/a" "$T/b"
printf 'wine' > "$T/loader"
ln "$T/loader" "$T/a/wine"
cp "$T/loader" "$T/b/wine"
is "same listing" "$(bundle_listing "$T/a")" "$(bundle_listing "$T/b")"

echo "== lock =="
build "OTHER NAME"
if /usr/bin/lockf -s -t 0 "$loader_root/.lock" true; then ok "lock released"; else bad "lock released" "free" "held"; fi

echo "== case twin =="
rm -rf "$loader_root"/*.app
mkdir -p "$loader_root/Twin.APP"
if [ -d "$loader_root/Twin.app" ]; then
  build "Twin"
  is "twin replaced" "Twin.app|" "$(apps)"
else
  ok "volume is case-sensitive, skipped"
fi

echo "== symlinked bundle =="
mkdir -p "$T/elsewhere.app"
rm -rf "$loader_root"/*.app
ln -s "$T/elsewhere.app" "$loader_root/Linked.app"
build "Linked"
is "symlink replaced by a real bundle" "launcher bundle updated" "$(cat "$log")"
if [ -L "$loader_root/Linked.app" ]; then bad "not a symlink" "dir" "symlink"; else ok "not a symlink"; fi
if [ -d "$T/elsewhere.app" ]; then ok "symlink target untouched"; else bad "symlink target untouched" "present" "gone"; fi

echo "== lock contention =="
build "Original"
before=$(plist_inode)
stage "Replacement"
exec 8>> "$loader_root/.lock"
/usr/bin/lockf -s -t 0 8
if (exec 8>&-; install_bundle); then
  bad "busy lock refuses installation" "failure" "success"
else
  ok "busy lock refuses installation"
fi
is "locked bundle untouched" "$before" "$(stat -f %i "$loader_root/Original.app/Contents/Info.plist")"
is "no replacement without lock" "Original.app|" "$(apps)"
exec 8>&-
install_bundle
is "retry after unlock succeeds" "Replacement.app|" "$(apps)"

echo "== rollback =="
for failure in install backup signal signal-installed missing-stage restore; do
  build "Original"
  before=$(plist_inode)
  mkdir -p "$loader_root/.Hidden.app" "$loader_root/Stray.app"
  stage "Replacement"
  staged_inode=$(stat -f %i "$loader_stage/Contents/Info.plist")
  if env funcs="$funcs" failure="$failure" loader_root="$loader_root" loader_app="$loader_app" \
      loader_work="$loader_work" loader_stage="$loader_stage" log="$log" /bin/sh -c '
    set -e
    eval "$funcs"
    mv() {
      case "$failure" in
        install|restore) [ "$1" != "$loader_stage" ] || return 1 ;;
        backup) [ "$1" != "$loader_root/Stray.app" ] || return 1 ;;
        missing-stage)
          if [ "$1" = "$loader_stage" ]; then rm -rf "$loader_stage"; return 1; fi ;;
      esac
      if [ "$failure" = restore ]; then
        case "$1" in "$loader_root"/.backup.*/Original.app) return 1 ;; esac
      fi
      command mv "$@" || return 1
      if [ "$failure" = signal ] && [ "$1" = "$loader_root/Original.app" ]; then
        /bin/sh -c '\''kill -TERM "$PPID"'\''
      fi
      if [ "$failure" = signal-installed ] && [ "$1" = "$loader_stage" ]; then
        /bin/sh -c '\''kill -TERM "$PPID"'\''
      fi
    }
    install_bundle
  '; then
    bad "$failure reports failure" "failure" "success"
  else
    ok "$failure reports failure"
  fi
  if [ "$failure" = signal-installed ]; then
    is "signal after rename keeps new bundle" "$staged_inode" "$(plist_inode)"
    is "signal after rename does not nest old bundles" "Replacement.app|" "$(apps)"
    is "signal after rename cleans staging" "0" "$(leftover)"
    if /usr/bin/lockf -s -t 0 "$loader_root/.lock" true; then ok "$failure releases lock"; else bad "$failure releases lock" "free" "held"; fi
    continue
  fi
  if [ "$failure" = restore ]; then
    is "failed rollback preserves backup" "$before" "$(stat -f %i "$loader_root"/.backup.*/Original.app/Contents/Info.plist)"
    mv "$loader_root"/.backup.*/Original.app "$loader_root/Original.app"
    rmdir "$loader_root"/.backup.*
  fi
  is "$failure keeps original name and inode" "$before" "$(stat -f %i "$loader_root/Original.app/Contents/Info.plist")"
  is "$failure restores visible bundles" "Original.app|Stray.app|" "$(apps)"
  if [ -d "$loader_root/.Hidden.app" ]; then ok "$failure keeps hidden bundle"; else bad "$failure keeps hidden bundle" "present" "missing"; fi
  if /usr/bin/lockf -s -t 0 "$loader_root/.lock" true; then ok "$failure releases lock"; else bad "$failure releases lock" "free" "held"; fi
  is "$failure cleans staging" "0" "$(leftover)"
done

echo "== launch Dock icon =="
icon_funcs=$(sed -n '/^find_client_root() {$/,/^case "\$verb" in$/p' "$SRC" | sed '$d')
icon_lines=$(sed -n '/^icon_arg=""$/,/^\[ -n "\$icon_arg" \] ||/p' "$SRC")
[ -n "$icon_funcs" ] && [ -n "$icon_lines" ] || { echo "FAIL: launch icon code not found"; exit 1; }
eval "$icon_funcs"
np_support="$T/support"
iconmaker="$np_support/iconmaker"
mkdir -p "$np_support" "$T/steam/appcache/librarycache/100"
printf '#!/bin/sh\nprintf "icon=abc123\\n"\n' > "$np_support/appinfo"
printf '#!/bin/sh\ncp "$1" "$2"\n' > "$iconmaker"
chmod 755 "$np_support/appinfo" "$iconmaker"
: > "$T/steam/appcache/appinfo.vdf"
printf 'game art' > "$T/steam/appcache/librarycache/100/abc123.jpg"
app_id=100
target=""
find_client_root "$T/steam/Steam.AppBundle/Steam/Contents/MacOS"
read_app_meta
loader_root="$T/launchers/100"
loader_res="$loader_root/new/Contents/Resources"
mkdir -p "$loader_res"
: > "$log"
eval "$icon_lines"
is "icon key set" "  <key>CFBundleIconFile</key><string>game</string>" "$icon_arg"
is "bundle gets the artwork" "game art" "$(cat "$loader_res/game.icns")"
is "artwork cached with the launcher" "game art" "$(cat "$loader_root/game.icns")"
is "artwork built" "icon built from $T/steam/appcache/librarycache/100/abc123.jpg" "$(cat "$log")"
rm -f "$iconmaker" "$loader_res/game.icns"
: > "$log"
eval "$icon_lines"
is "cached artwork reused" "icon reused from $T/steam/appcache/librarycache/100/abc123.jpg" "$(cat "$log")"
is "reused artwork copied" "game art" "$(cat "$loader_res/game.icns")"
rm "$T/steam/appcache/librarycache/100/abc123.jpg" "$loader_res/game.icns"
: > "$log"
eval "$icon_lines"
is "no artwork, no icon key" "" "$icon_arg"
is "no artwork logged" "no icon resolved, launching without one" "$(cat "$log")"
if [ -d "$np_support/shortcut-icons" ]; then bad "launch leaves shortcut cache alone" "absent" "present"; else ok "launch leaves shortcut cache alone"; fi

echo "== session lasts as long as the shim =="
session_trap=$(sed -n '/^terminate() {$/,/^trap terminate TERM INT HUP$/p' "$SRC")
session_wait=$(sed -n '/^open -n -W -a "\$loader_app"/,/^exit \$status$/p' "$SRC")
[ -n "$session_trap" ] && [ -n "$session_wait" ] || { echo "FAIL: session code not found"; exit 1; }
{
  printf 'log=%s\nopen() { sleep "$1"; return "$2"; }\n' "$T/session.log"
  printf 'kill_wine_prefix() { echo kill >> "%s"; }\n' "$T/session.ev"
  printf '%s\n' "$session_trap"
  printf 'set -- "$1" "$2"\nloader_app=x\n'
  printf '%s\n' "$session_wait" | sed 's/open -n -W -a "\$loader_app" "\$@"/open "$@"/'
} > "$T/session.sh"
grep -q '^open "\$@"' "$T/session.sh" || { echo "FAIL: session launch line not rewritten"; exit 1; }
: > "$T/session.ev"
start=$(date +%s)
rc=0; sh "$T/session.sh" 3 7 || rc=$?
is "the shim's exit status is the session's" 7 "$rc"
is "the session waits for the shim" yes "$([ $(($(date +%s) - start)) -ge 3 ] && echo yes || echo no)"
is "the prefix is torn down once" kill "$(cat "$T/session.ev")"
: > "$T/session.ev"
start=$(date +%s)
sh "$T/session.sh" 30 0 & sp=$!
sleep 1
kill -TERM "$sp"
rc=0; wait "$sp" || rc=$?
is "exit game ends the session" 143 "$rc"
is "exit game does not wait out the shim" yes "$([ $(($(date +%s) - start)) -lt 5 ] && echo yes || echo no)"
is "exit game tears the prefix down" yes "$(grep -q kill "$T/session.ev" && echo yes || echo no)"

echo '== inherited log writer =='
(
  loader_macos="$T"
  WINELOADER="$T/fake-wine"
  eval "cat > \"\$loader_macos/launcher\" <<LAUNCHER
$launcher_body"
  printf '%s\n' '#!/bin/sh' 'sleep 4 &' 'printf final-marker' 'exit 37' > "$WINELOADER"
  chmod +x "$WINELOADER"
)
start=$(date +%s)
rc=0; sh "$T/launcher" || rc=$?
is 'inherited log writer does not delay shutdown' yes "$([ $(($(date +%s) - start)) -lt 3 ] && echo yes || echo no)"
is 'Wine exit status retained' 37 "$rc"
is 'unterminated tail retained' final-marker "$(tail -c 12 "$loader_root/notproton-wine.log")"

echo '== Game Mode helper and logger =='
export HOME="$T/home"
np_support="$HOME/Library/Application Support/notproton"
CX_ROOT="$T/runner"
mkdir -p "$np_support" "$CX_ROOT/lib/apple_crossarchitecture" "$T/game dir" "$T/bin"
printf '%s\n' '#!/bin/sh' 'echo 27.1' > "$T/bin/sw_vers"
chmod +x "$T/bin/sw_vers"
export PATH="$T/bin:$PATH" NOTPROTON_GAME_CWD="$T/game dir"
loader_macos="$T"
WINELOADER="$T/fake wine"
cat > "$WINELOADER" <<'WINE'
#!/bin/sh
printf '%s\n' "$PWD" "$#" "$@" > "$HOME/args"
sleep 4 &
printf final-marker
exit 37
WINE
chmod +x "$WINELOADER"
for mode in missing native cross; do
  wine_unix="$CX_ROOT/lib/wine/aarch64-unix"
  if [ "$mode" = native ]; then
    wine_unix="$CX_ROOT/lib/wine/x86_64-unix"
    cat > "$np_support/ownlaunch" <<'HELPER'
#!/bin/sh
printf '%s\n' "$1" "$2" "$3" > "$HOME/helper"
shift 3
exec "$@"
HELPER
    chmod +x "$np_support/ownlaunch"
  fi
  eval "cat > \"\$loader_macos/launcher\" <<LAUNCHER
$launcher_body"
  rc=0; NOTPROTON_FEATURE_DYLIBS='test path' sh "$T/launcher" --env 'a=b c' '' || rc=$?
  is "$mode status" 37 "$rc"
  is "$mode cwd and argv" "$(printf '%s\n' "$T/game dir" 3 --env 'a=b c')" "$(cat "$HOME/args")"
  is "$mode logger drained" final-marker "$(tail -c 12 "$loader_root/notproton-wine.log")"
  is "$mode pipe removed" '' "$(find "$loader_root" -type p)"
  if [ "$mode" = cross ]; then
    is 'CrossArch helper arguments' "$(printf '%s\n' NOTPROTON_4K_PAGES=1 NOTPROTON_NO_DISCLAIM=1 'DYLD_INSERT_LIBRARIES=test path')" "$(cat "$HOME/helper" 2>/dev/null)"
  else
    is "$mode bypasses helper" no "$(if test -e "$HOME/helper"; then echo yes; else echo no; fi)"
  fi
done
[ "$fails" -eq 0 ] || { echo "launchercheck: $fails failed"; exit 1; }
echo "launchercheck: all passed"
