# Wine 11.18 macOS driver for DXMT 0.80

These patches expose a partial `macdrv_functions` table for DXMT, not Wine's raw window data. Wine puts the client view in slot 3; DXMT expects slot 4 (counting from 1). `window.c` returns a thread-local adapter and holds Wine's window data until release. If the client view is missing, `cocoa_window.m` gets the window's content view on the main thread. Pair each get with release before another get on that thread. Recheck the layout and callbacks before changing either version.

## Local payload only

The [standard build](../../CONTRIBUTING.md#build-a-standard-app-from-source) uses WineHQ graphics without this driver. Guided setup does not fetch it. The DXMT layer alone is not a substitute. Only a build with a verified driver offers the shared DXMT path during first setup. An invalid driver must stop setup, not silently switch graphics modes.

Use `make app` for a private test; `make app-zip` and `make packagecheck` must reject any bundle containing this local input. Keep the original signed bytes intact.

Pass `ISOTOPE_DRIVER=/absolute/path/to/winemac-dxmt-11.18.so` to `make app-payload` for a local build. The next invocation without it removes the optional file from the build payload, not from installed support folders. The required bridge manifest stays unchanged. Do not commit the binary, sign it again, or distribute a build containing it.

To check staging from the repository root without building an app, set `ISOTOPE_DRIVER` to the local file printed below and run:

```bash
payload=$(mktemp -d "${TMPDIR:?}/payload.XXXXXX")
make app-payload-driver APP_PAYLOAD="$payload" ISOTOPE_DRIVER="${ISOTOPE_DRIVER:?}"
(cd app && ISOTOPE_DRIVER="$payload/bridge/winemac-dxmt-11.18.so" swift test --filter BridgePayloadTests)
make app-payload-driver APP_PAYLOAD="$payload" ISOTOPE_DRIVER=
```

SwiftPM can strip the driver during resource processing. Check the signed app in a disposable checkout with build prerequisites staged and `ISOTOPE_DRIVER` set. Start with a fresh output, then rebuild without the opt-in:

```bash
set -eu
app=out/FreshCheck.app
test ! -e "$app"
check_app() {
    make app APP_SIGN_ID=- APP_BUNDLE="$app" ISOTOPE_DRIVER="$1"
    codesign --verify --strict "$app"
    payload=$(find "$app/Contents/Resources/NotProtonApp_NotProtonApp.bundle" -maxdepth 3 -type d -name payload)
    test -d "$payload"
    cmp out/generated/compat_run.sh "$payload/run"
    driver="$payload/bridge/winemac-dxmt-11.18.so"
}
check_app "${ISOTOPE_DRIVER:?}"
cmp "$ISOTOPE_DRIVER" "$driver"
# With the pinned Wine Staging 11.18 and DXMT 0.80 archives (absolute paths),
# exercise the signed payload in a fresh support tree, then repeat setup.
export ISOTOPE_WINE_ARCHIVE="${ISOTOPE_WINE_ARCHIVE:?}"
export ISOTOPE_DXMT_ARCHIVE="${ISOTOPE_DXMT_ARCHIVE:?}"
ISOTOPE_PACKAGED_PAYLOAD="$PWD/$payload" swift test --package-path app --filter freshPackagedSetup
check_app ''
test ! -e "$driver"
```

## Rebuild just the driver

Start in the Isotope root in Bash. Set `WINE_REPO` to a local clone of [Wine](https://github.com/wine-mirror/wine) containing `wine-11.18`. Only committed source is extracted. The reference build used Apple Clang 21.0.0 for configure, macOS SDK 27.3 with deployment target 15.0, Homebrew Bison 3.8.2 and Homebrew LLVM 23.1.7 for make. Have Wine's build prerequisites (including MinGW-w64) on PATH, with Apple `clang` first initially. Adjust the Homebrew prefix if needed. Use an empty build directory: changing PATH does not invalidate existing objects.

```bash
set -euo pipefail
patches="$PWD/bridge/winemac-dxmt"
rev=7b3fff76fa5178f6ce0141b2c776afa2a822f101
work=$(mktemp -d "${TMPDIR:?}/winemac.XXXXXX")
mkdir "$work/src" "$work/build"
git -C "${WINE_REPO:?}" archive "$rev" | tar -xf - -C "$work/src"
set -- "$patches/window.c.patch" "$patches/cocoa_window.m.patch"
git -C "$work/src" apply --check "$@"
git -C "$work/src" apply "$@"
cd "$work/build"
export PATH="/opt/homebrew/opt/bison/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=15.0
../src/configure --enable-archs=i386,x86_64 --without-freetype --without-x \
  --host=x86_64-apple-darwin 'CC=clang -arch x86_64' 'CXX=clang++ -arch x86_64'
llvm=/opt/homebrew/opt/llvm/bin
test -x "$llvm/clang"
f=dlls/winemac.drv/winemac.so
PATH="$llvm:$PATH" make -s -j4 "$f"
LLVM_BIN="$llvm" bash "$patches/link-release.sh"
```

Use the printed `winemac-dxmt-11.18.so` path, not make's `winemac.so`. The developer-only final link uses a fixed object order and `-Wl,-S` to omit build paths from the debug map. It writes to a fresh directory under `TMPDIR` and checks the architecture, `_macdrv_functions` export and both SHA-256 digests:

- Whole file (`DXMTVariant.v080.driver`): `c2df87e37ae192141fd55ccdd12d0df5e8e5a631dc4a37e37ef40b133ac63789`
- `__TEXT,__text` (diagnostic only): `003b13fb7de3d5296f5bc85c813d6a331095cb1070db168d71d4d82120c50696`

## Reproducible baseline

Two independent clean builds produce byte-identical drivers. The baseline holds only while all of these stay fixed:

- Deployment target: `MACOSX_DEPLOYMENT_TARGET=15.0` (set by the build recipe; a different target changes `LC_BUILD_VERSION`)
- Compiler/linker: Homebrew LLVM clang 23.1.7 (`/opt/homebrew/opt/llvm/bin/clang`), linking via Apple `/usr/bin/ld`
- SDK: macOS 27.3 (Xcode `MacOSX.sdk`); configure probes with Apple clang 21.0.0
- Wine source: rev `7b3fff76fa5178f6ce0141b2c776afa2a822f101` plus `window.c.patch` and `cocoa_window.m.patch`

Two clean build directories produced byte-identical release drivers with the reference toolchain. This does not establish compatibility with other Wine builds, clean-Mac provisioning or gameplay. Nothing here installs or distributes a runtime.

Wine's `dlls/winemac.drv` sources credit Alexandre Julliard, David Metcalfe, Alex Korobka and Ken Thomases for CodeWeavers Inc. The upstream files are [LGPL-2.1-or-later](https://github.com/wine-mirror/wine/blob/7b3fff76fa5178f6ce0141b2c776afa2a822f101/LICENSE). Preserve their notices and review licensing and corresponding-source obligations before redistribution.
