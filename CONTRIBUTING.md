# Contributing to Isotope

Start with [Isotope issues](https://github.com/Hypernumeric/Isotope/issues) and check for related work. Describe the problem, how to reproduce it, and what you verified. Small, focused changes are easier to reconcile with [NotNotProton](https://github.com/NotNotProtonDev/NotNotProton) and [NotProton](https://github.com/NotProtonNot/NotProton). Keep those upstreams read-only and preserve their credits.

- Keep free WineHQ working. Steam owns the library, installs, and Play. Isotope handles setup and settings. Prefer a general fix over a launcher branch for one AppID.
- Keep the module, bundle identifier, support paths, `notproton.dylib`, and compatibility tool IDs stable. Steam settings and existing installations use them. Use **Isotope** in user-facing copy.
- Reproduce bugs with fixtures first. Use synthetic account data, saves, and paths. Never submit raw logs, credentials, Steam data, prefixes, local overrides, build products, or the optional driver.

## Build a standard app from source

Use a fresh **Git checkout** in a path without spaces on Apple silicon. Build in a disposable macOS account or VM, not a daily Steam installation. Select full Xcode with Swift 6.2 or newer and a macOS 26 or newer SDK. The deployment target is macOS 15; checking it isn’t a test on that OS. Have Git, CMake, Python 3 with `venv`, Node.js, and Homebrew available. Allow room for two Wine build trees. Dependency retrieval needs network access.

The [macOS workflow](.github/workflows/app.yml) records the toolchain and pins Dobby and the font tools. From the repository root in Bash, for a fresh checkout with no `vendor/dobby`:

```bash
set -euo pipefail
unset ISOTOPE_DRIVER NOTPROTON_TEST_WINE ISOTOPE_PACKAGED_APP ISOTOPE_PACKAGED_PAYLOAD
xcodebuild -version
swift --version
xcrun --sdk macosx --show-sdk-version
brew install mingw-w64 bison flex fontforge gpatch
git clone --no-checkout https://github.com/jmpews/Dobby.git vendor/dobby
git -C vendor/dobby checkout 5dfc8546954ce3b3198132ab13fddb89ee92cdd7
make dobby
make all overlay-shim iconmaker appinfo
make bridge
python3 -m venv scratch/fontvenv
scratch/fontvenv/bin/pip install 'afdko==4.0.3' 'fonttools==4.66.1'
export PATH="$PWD/scratch/fontvenv/bin:$PATH"
make fonts
make app-zip APP_SIGN_ID=-
```

`make bridge` prepares the pinned Wine **source** for the Steam bridge. It does not install the WineHQ **runtime** used by a player. An incremental `make app` can keep previously staged bridge files. Archive verification requires all five bridge build outputs in the same checkout and compares them to the staged copies. `make app-zip` builds `out/Isotope.app`, checks it, and creates `out/Isotope.zip` locally. The `-` identity is ad hoc, not Developer ID signing or notarization. These are build steps, not instructions to run install targets or modify Steam. Do not run the app to check a build.

The archive check rejects unexpected files, stale resources, missing font licenses and embedded local build paths, even when the app is correctly signed. Wine sets the bridge’s source paths at configure time. A cached Wine tree built before this check can still embed the old paths. It compares copied files with their inputs, not just the staging directory. Keep private data out of build directories. If the inventory check fails, inspect the named path and rebuild in a fresh checkout; use `fonts/build.sh --rebuild` for a stale font cache in a disposable checkout. A ZIP left over from an earlier run is not evidence of a successful build.

A fresh standard app has no patched DXMT driver. It must offer standard WineHQ graphics, **not** require a developer file. A local driver build is a separate experiment: see the [driver notes](bridge/winemac-dxmt/README.md). An invalid driver is an error, not permission to replace the pinned hash. Never upload the driver, a modified runner, or a bundle containing either.

## Test the checkout and the archive

Run these after the build in the same disposable environment. Keep `NOTPROTON_TEST_WINE` unset. Don’t point tests at a real Steam account or Wine prefix. A temporary home alone does not isolate macOS dialogs or processes.

```bash
set -euo pipefail
make -s launchercheck compatcheck compatsvc-check webpatch-fixtures panel-behavior
make -s defaults-check defaults-drift ownlaunch-check
python3 -B validate_profiles.py
make -s l10ncheck
extracted=$(mktemp -d "${TMPDIR:?}/isotope-archive.XXXXXXXX")
ditto -x -k out/Isotope.zip "$extracted"
app="$extracted/Isotope.app"
make -s packagecheck APP_BUNDLE="$app"
ISOTOPE_PACKAGED_APP="$app" make -s app-tests
git diff --check
```

- **Launcher:** Always run `make launchercheck` after changes to `dylib/feats/compat_run.sh` or the profile generator. Edit source, not `out/generated/compat_run.sh`. `packagecheck` compares regenerated, packaged, and embedded launchers, checks both version fields against `dylib/version.h`, matches executable build UUIDs against SwiftPM, verifies signatures, notices, deployment targets, translations and payload contents, then exercises the extracted launcher, graphics staging, routing, bridge, and log rotation. Check for failed or skipped cases, not only the exit code.
- **Localization:** Update `app/Sources/NotProtonApp/Resources/Localization/Localizable.xcstrings` for Italian and Simplified Chinese. Preserve substitutions, including their types and positions. Rebuild before `l10ncheck` so the extracted strings are current. A passing catalog alone doesn’t prove the compiled tables in the app are current. The Steam panel has separate strings and tests in `dylib/feats/webpatch.c` and `dylib/tests/panel-behavior/`. For upstream merges, the optional local setting `git config merge.xcstrings.driver 'python3 helpers/merge-xcstrings.py %O %A %B'` merges independent keys; resolve actual conflicts by hand.
- **Packaged setup tests:** `ISOTOPE_PACKAGED_APP` alone exercises the packaged profiles, launcher registration, host repair and setup preflight. For the offline installation-order tests, also set `ISOTOPE_PACKAGED_PAYLOAD` to the `payload` directory inside that same app’s `NotProtonApp_NotProtonApp.bundle`, and `ISOTOPE_WINE_ARCHIVE` and `ISOTOPE_DXMT_ARCHIVE` to local copies of the pinned WineHQ Staging 11.18 and DXMT 0.80 archives. Use absolute paths and rerun `make -s app-tests` in the disposable account. Leave `ISOTOPE_DRIVER` unset for the standard build. Only private tests set it to the verified input used to build that app. The tests reject a mismatched package or graphics mode. These fixtures do not test live downloads or Steam Play.
- **Regression coverage:** Run the remaining hermetic targets in [app.yml](.github/workflows/app.yml) before release. With ShellCheck 0.11.0 on `PATH`, verify `shellcheck --version` and run `make scriptcheck runcheck` as in [lint.yml](.github/workflows/lint.yml). Missing tools can result in skipped checks. Record any skips, particularly the opt-in real Wine rebuild and tests requiring private inputs.

## Release checklist

A source checkpoint, a verified local archive, and a tested installation are different results. Record the exact revision, toolchain, package checksum, and evidence for each check.

- [ ] Inspect the intended diff, including new test files. Preserve `LICENSE*`, [NOTICE](NOTICE), [third-party notices](THIRD_PARTY_NOTICES.md), and upstream attribution. Exclude private and generated files. Review Steamworks SDK terms, bridge headers, GPL/LGPL corresponding source, Dobby and font licenses before considering binary distribution.
- [ ] Build the standard archive from a clean checkout without private inputs, stale staged files, or a developer cache. Check the version in `dylib/version.h` against both bundle version fields. The payload’s `build-time` comes from `git log -1 --format=%ct`. Do not install different bytes under the same build identity or bypass a downgrade or ownership refusal.
- [ ] Verify the extracted archive above. Separately test that a private build cannot pass the archive check, and that rebuilding without the optional input leaves no driver. Do not publish the private build as a test artifact.
- [ ] In an authorized, disposable Mac environment with a clean Valve client, no support data, and no preinstalled Wine, follow [first setup](README.md#first-setup). Check Cancel, a client reopening, a failed download, a modified client, and successful setup. Verify real downloads and prompts; preloaded archives and fake clients don’t establish this. Inspect Home and Profiles in light and dark mode.
- [ ] With backups and explicit permission, test multiple Windows games with blank launch options, including an unprofiled game. Record whether Play works **before** reselecting a tool, whether the game reaches a usable menu, and whether it exits cleanly. Check a native Mac game, an explicit alternative tool, and an opt-out remain unchanged. Test save conflicts with disposable data only; cancel if a real save needs a decision.
- [ ] Verify upgrade, refusal of a stale or foreign install, and rollback. With Steam closed, **Repair Steam** restores Valve’s bundle, not support files or saves. Compare against the pre-test backup and verify normal Steam startup. Test removal separately on disposable data.

The manual [release workflow](.github/workflows/release.yml) requests a version and calls the read-only app workflow. It verifies the short version and checks the archive on that runner. It does **not** upload the app, publish a release, or approve distribution. Signing, notarization, licensing review, live testing, and release authorization remain separate.
