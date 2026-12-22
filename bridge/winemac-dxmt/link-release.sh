#!/bin/bash
# Run from the configured Wine build directory after make (see README.md).
set -euo pipefail
export LC_ALL=C
# Reproducible baseline: the deployment target must match the compile step or
# LC_BUILD_VERSION drifts. Verified with LLVM clang 23.1.7, Apple /usr/bin/ld,
# SDK 27.3, wine rev 7b3fff76 (see README.md "Reproducible baseline").
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
llvm=${LLVM_BIN:-/opt/homebrew/opt/llvm/bin}
release=$(mktemp -d "${TMPDIR:?}/winemac-release.XXXXXX")
out="$release/winemac-dxmt-11.18.so"

# Keep link order fixed and omit the debug map containing build paths.
objects=(
  clipboard cocoa_app cocoa_clipboard cocoa_cursorclipping cocoa_display
  cocoa_event cocoa_main cocoa_opengl cocoa_status_item cocoa_window
  display event gdi image keyboard macdrv_main mouse opengl surface systray
  vulkan window
)
inputs=()
for name in "${objects[@]}"; do inputs+=("dlls/winemac.drv/$name.o"); done
"$llvm/clang" -arch x86_64 -std=gnu23 -m64 -Wl,-S -o "$out" -dynamiclib \
  -install_name @rpath/winemac.so -Wl,-rpath,@loader_path/ \
  "${inputs[@]}" dlls/ntdll/ntdll.so dlls/win32u/win32u.so \
  -framework AppKit -framework Carbon -framework Foundation -framework IOKit \
  -framework Metal -framework OpenGL -framework QuartzCore -framework Security

cd "$release"
file "$out" | grep 'Mach-O .* x86_64$'
nm -gU "$out" | grep ' _macdrv_functions$'
"$llvm/llvm-objcopy" --dump-section __TEXT,__text=driver.text "$out" driver.copy
printf '%s  driver.text\n' 003b13fb7de3d5296f5bc85c813d6a331095cb1070db168d71d4d82120c50696 | shasum -a 256 -c -
printf '%s  winemac-dxmt-11.18.so\n' c2df87e37ae192141fd55ccdd12d0df5e8e5a631dc4a37e37ef40b133ac63789 | shasum -a 256 -c -
printf 'Driver: %s\n' "$out"
