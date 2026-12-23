"""Check a driver-free macOS bundle against this checkout, without installing it."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

NOTICES = ("LICENSE", "LICENSE.fonts", "LICENSE.lsteamclient", "LICENSE.steam-shim",
           "NOTICE", "THIRD_PARTY_NOTICES.md")
LANGUAGES = ("it", "zh-Hans")
HELPERS = ("appinfo", "iconmaker", "overlay-shim.dylib", "ownlaunch", "plugin-host.dylib")
# build/fonts is an ignored cache, not an authoritative list of what can ship.
FONT_FILES = ("alt/arial.ttf", "arial.ttf", "arialbd.ttf", "cour.ttf", "courbd.ttf", "georgia.ttf",
              "lucon.ttf", "malgun.ttf", "micross.ttf", "msgothic.ttc", "msyh.ttf", "msyhbd.ttf",
              "nirmala.ttf", "simsun.ttc", "times.ttf")
FONT_LICENSES = ("liberation-fonts/LICENSE", "noto/LICENSE", "source-han-sans/LICENSE.txt",
                 "ume/license.html")


def require(ok, reason):
    if not ok:
        raise SystemExit(f"packagecheck: {reason}")


def digest(path):
    h = sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def files(root):
    # Unlike globbing or a shell pipeline, a failed directory scan is fatal.
    require(root.is_dir() and not root.is_symlink(), f"missing or linked {root}")
    for item in root.iterdir():
        require(not item.is_symlink(), f"linked resource: {item}")
        if item.is_dir():
            yield from files(item)
        else:
            require(item.is_file(), f"non-regular resource: {item}")
            yield item


def uuids(path):
    output = subprocess.check_output(["xcrun", "dwarfdump", "--uuid", path], text=True)
    return {tuple(line.split()[1:3]) for line in output.splitlines() if line.startswith("UUID:")}


def verify_app(app, products):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    source = plistlib.loads(Path("app/Info.plist").read_bytes())
    header = Path("dylib/version.h").read_text(encoding="utf-8")
    versions = re.findall(r'^#define NOTPROTON_VERSION "([^"\n]+)"$', header, re.M)
    require(len(versions) == 1, "expected one version in dylib/version.h")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        require(info.get(key) == versions[0], f"{key} differs from dylib/version.h")
    for key in ("CFBundleExecutable", "CFBundleName", "CFBundleIdentifier"):
        require(info.get(key) == source[key], f"{key} differs from app/Info.plist")
    # The final rpath, deployment target and signature change the binary's bytes,
    # but not its architecture/build UUIDs. A valid signature alone allows a stale app.
    name = source["CFBundleExecutable"]
    binary = app / "Contents/MacOS" / name
    original = uuids(products / name)
    require(os.access(binary, os.X_OK) and original and original == uuids(binary),
            "wrong app executable for this SwiftPM build")
    return name


def verify_localizations(resources, module_resources):
    # SwiftUI and String(localized:) read the main app, not the SwiftPM bundle.
    catalog = Path("app/Sources/NotProtonApp/Resources/Localization/Localizable.xcstrings")
    entries = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
    for language in LANGUAGES:
        path = resources / f"{language}.lproj/Localizable.strings"
        require(path.is_file(), f"missing localized table: {path.name} ({language})")
        require(digest(path) == digest(module_resources / path.relative_to(resources)),
                f"different SwiftPM and app translations: {language}")
        compiled = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))
        translated = {}
        for key, entry in entries.items():
            unit = entry.get("localizations", {}).get(language, {}).get("stringUnit", {})
            if unit.get("state") == "translated":
                translated[key] = unit["value"]
        require(translated, f"no translations for {language}")
        for key, value in translated.items():
            require(compiled.get(key) == value, f"missing or stale {language} translation: {key!r}")
        require(compiled.keys() == translated.keys(), f"unexpected {language} translation")
        print(f"PASS {language}: {len(translated)} compiled translations", flush=True)


def expected_files(resources, payload, executable, bridge, output, products):
    # A stale file copied from staging into both SwiftPM and the signed app can
    # match every downstream copy. Start with the reviewed inputs instead.
    contents = resources.parent
    module = payload.parent
    checked_elsewhere = {contents / "Info.plist", contents / "_CodeSignature/CodeResources",
                         contents / "MacOS" / executable, payload / "notproton.dylib",
                         payload / "games.json", payload / "build-time", payload / "run", *bridge}
    checked_elsewhere.update(payload / name for name in HELPERS)
    checked_elsewhere.update(root / f"{lang}.lproj/Localizable.strings"
                             for root in (resources, module) for lang in LANGUAGES)
    expected = dict.fromkeys(checked_elsewhere)

    def copy(destination, source):
        require(source.is_file() and not source.is_symlink() and source.stat().st_size,
                f"missing, linked or empty build input: {source}")
        expected[destination] = digest(source)

    bundle = resources / "NotProtonApp_NotProtonApp.bundle"
    info = bundle / "Contents/Info.plist" if module != bundle else bundle / "Info.plist"
    original = products / info.relative_to(resources)
    if original.is_file():
        copy(info, original)
    for notice in NOTICES:
        copy(resources / notice, Path(notice))
    copy(resources / "LICENSE.dobby", Path("vendor/dobby/LICENSE"))
    copy(resources / "NotProton.icns", output / "icon/NotProton.icns")
    if (output / "icon/Assets.car").is_file():
        copy(resources / "Assets.car", output / "icon/Assets.car")
    for name in FONT_FILES:
        copy(payload / "fonts" / name, Path("build/fonts") / name)
    for name in FONT_LICENSES:
        copy(payload / "fonts" / name, Path("fonts") / name)
    sources = Path("app/Sources/NotProtonApp/Resources")
    for name in ("payload.manifest", "valve-packages.manifest"):
        copy(module / name, sources / name)
    signatures = Path("signatures/macos.arm64")
    for folder, pattern, target in ((sources, "detour*.bin", module),
                                    (signatures, "*.json", payload / signatures)):
        tracked = subprocess.check_output(["git", "ls-files", "-z", "--", folder / pattern])
        names = [Path(os.fsdecode(p)) for p in tracked.split(b"\0") if p]
        require(names, f"no tracked {pattern} in {folder}")
        for source in names:
            require(source.parent == folder, f"unexpected nested resource: {source}")
            copy(target / source.name, source)
    return expected


def check_inventory(shipped, expected, payload):
    for path in sorted(shipped.keys() - expected.keys()):
        kind = "payload" if payload in path.parents else "resource"
        raise SystemExit(f"packagecheck: unexpected {kind}: {path}")
    licenses = {payload / "fonts" / name for name in FONT_LICENSES}
    for path, checksum in expected.items():
        kind = "font license" if path in licenses else "resource"
        require(path in shipped and (checksum is None or checksum == shipped[path]),
                f"missing or stale {kind}: {path}")


def exercise_inventory(shipped, expected, payload):
    # Exercise the refusal paths without modifying the signed app or the checkout.
    cases = ((payload / "extra.json", "extra", "unexpected payload"),
             (payload / "signatures/macos.arm64/extra.json", "extra", "unexpected payload"),
             (payload.parent / "extra.json", "extra", "unexpected resource"),
             (payload.parent / "valve-packages.manifest", "stale", "stale resource"),
             (payload / "fonts/noto/LICENSE", None, "font license"))
    for path, change, reason in cases:
        candidate = shipped.copy()
        if change is None:
            del candidate[path]
        else:
            candidate[path] = change
        try:
            check_inventory(candidate, expected, payload)
        except SystemExit as error:
            require(reason in str(error), f"wrong inventory refusal: {error}")
        else:
            raise SystemExit(f"packagecheck: accepted invalid inventory: {path}")
    print(f"PASS {len(cases)} archive inventory refusal cases", flush=True)


def verify_build_paths(shipped, app):
    # Signed code can still contain local paths in Mach-O debug maps or DWARF.
    # Report only the affected package entry, never a developer's home path.
    checkout = os.fsencode(Path.cwd()) + b"/"
    personal = re.compile(rb"/Users/(?!Shared/)[^/\x00\r\n]{1,255}/")
    for path in shipped:
        data = path.read_bytes()
        require(checkout not in data and not personal.search(data),
                f"local build path in {path.relative_to(app)}; rebuild in a fresh checkout")


def verify(args):
    app = args.app
    resources = app / "Contents/Resources"
    bundle = resources / "NotProtonApp_NotProtonApp.bundle"
    # SwiftPM may put copied resources at the bundle root or in Contents/Resources.
    candidates = [p for p in (bundle / "payload", bundle / "Contents/Resources/payload")
                  if p.is_dir()]
    require(len(candidates) == 1, "expected exactly one SwiftPM payload")
    payload = candidates[0]
    # Consume the same source:destination mapping as make app-payload. A local
    # incremental build can keep a staged bridge, but an archive needs the inputs.
    expected_bridge = {}
    for spec in args.bridge:
        source, _, name = spec.rpartition(":")
        require(source and name and name not in (".", "..") and Path(name).name == name,
                f"invalid bridge mapping: {spec}")
        destination = payload / "bridge" / name
        require(destination not in expected_bridge, f"duplicate bridge destination: {name}")
        expected_bridge[destination] = Path(source)
    shipped = {}
    for path in files(app):
        name = path.name.lower()
        require(not name.startswith("winemac-dxmt") and not name.endswith((".log", ".log.old")),
                f"private build input: {path}")
        if name.endswith(".so") or payload / "bridge" in path.parents:
            require(path in expected_bridge, f"unrecognized bridge or library: {path}")
        checksum = digest(path)
        require(checksum != args.driver_sha256, f"local-only driver: {path}")
        shipped[path] = checksum
    for path in expected_bridge:
        require(path.is_file() and path.stat().st_size, f"missing bridge: {path}")
    verify_localizations(resources, payload.parent)

    # The release toolchain strips selected Mach-O files during the resource
    # copy. Compare *all* shipped bytes with its output. For the stripped
    # inputs also check that the same architectures and build UUIDs survived.
    products = subprocess.check_output(
        ["swift", "build", "--package-path", "app", "-c", "release", "--show-bin-path"],
        text=True).strip()
    products = Path(products)
    executable = verify_app(app, products)
    expected = expected_files(resources, payload, executable, expected_bridge, args.hook.parent, products)
    check_inventory(shipped, expected, payload)
    if args.exercise:
        exercise_inventory(shipped, expected, payload)
    packaged = {p.relative_to(payload): h for p, h in shipped.items() if payload in p.parents}
    compiled = products / payload.relative_to(resources)
    require(packaged == {p.relative_to(compiled): digest(p) for p in files(compiled)},
            "SwiftPM release resources and packaged payload differ")
    staged = {p.relative_to(args.staged): digest(p) for p in files(args.staged)}
    require(packaged.keys() == staged.keys(), "staged and packaged file lists differ")
    for name in HELPERS:
        source = args.hook.parent / name
        require(source.is_file() and not source.is_symlink() and source.stat().st_size
                and staged[Path(name)] == digest(source), f"missing or stale staged helper: {name}")
    for destination, source in expected_bridge.items():
        require(source.is_file() and not source.is_symlink() and source.stat().st_size,
                f"missing bridge build input: {source}; run make bridge")
        require(staged[destination.relative_to(payload)] == digest(source),
                f"stale staged bridge: {destination.name}; rebuild the app")
    for rel, checksum in staged.items():
        if packaged[rel] == checksum:
            continue
        require(str(rel) in ("appinfo", "iconmaker", "bridge/x86_64-unix-lsteamclient.so",
                             "bridge/aarch64-unix-lsteamclient.so"), f"changed resource: {rel}")
        original = uuids(args.staged / rel)
        require(original and original == uuids(payload / rel), f"wrong Mach-O build: {rel}")
    require((payload / "games.json").read_bytes() == Path("profiles/games.json").read_bytes(),
            "stale profiles")
    stamp = subprocess.check_output(["git", "log", "-1", "--format=%ct"]).strip()
    require(stamp.isdigit() and (payload / "build-time").read_bytes().strip() == stamp,
            "wrong build checkpoint")
    run = payload / "run"
    require(os.access(run, os.X_OK), "packaged launcher is not executable")
    with tempfile.TemporaryDirectory(prefix="isotope-regen-") as work:
        fresh = Path(work) / "run"
        subprocess.run([args.generated.with_name("profile-launcher"), "dylib/feats/compat_run.sh",
                        "profiles/games.json", fresh], check=True)
        launcher = fresh.read_bytes()
    require(launcher and launcher == args.generated.read_bytes() == run.read_bytes(),
            "regenerated, built and packaged launchers differ")
    hook = (payload / "notproton.dylib").read_bytes()
    require(launcher + b"\0" in hook, "built launcher missing from embedded hook")
    require(hook == args.hook.read_bytes(), "packaged hook differs from this build")
    verify_build_paths(shipped, app)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    print(f"PASS {app.name}: signature, version, executable, notices, {len(packaged)} payload files, "
          "generated/packaged/embedded launcher, local driver excluded", flush=True)
    return run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("app", "staged", "generated", "hook"):
        parser.add_argument(key, type=Path)
    parser.add_argument("--driver-sha256", required=True)
    parser.add_argument("--bridge", nargs="+", required=True, metavar="SOURCE:NAME")
    parser.add_argument("--exercise", action="store_true")
    args = parser.parse_args()
    run = verify(args)
    if args.exercise:
        for test in ("launchercheck", "featstagecheck", "routecheck", "bridgecheck"):
            subprocess.run(["/bin/sh", f"dylib/tests/{test}.sh", run], check=True)
        subprocess.run(["python3", "dylib/tests/logcheck.py", run], check=True)


if __name__ == "__main__":
    main()
