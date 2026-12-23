# Isotope

Isotope helps you play Windows games in **Steam on your Mac**. It sets up free WineHQ and adds a compatibility tool to Steam. You still use your Steam library to browse, install, and play games. **You don’t need CrossOver or a profile for every game.**

**In development.** This is a source checkout, not a public release. [Build and verification instructions](CONTRIBUTING.md) are for developers. A successful build doesn’t mean a particular game will work.

## Before you start

- Use an Apple silicon Mac with macOS 15 or later, Rosetta for x86-64 Wine, and the macOS Steam client from Valve. NTFS libraries are unsupported.
- **Setup modifies and re-signs Steam.app.** Back up Steam, your compatibility settings, Wine prefixes, and saves first. A prefix is a game’s Windows environment; some saves live outside it, including in your Mac’s Documents folder.
- Start with an unmodified, up-to-date Steam client. If another integration already manages Steam, **stop**. Don’t install over it, delete folders by name, or bypass a verification warning. Some internal names, including `notproton` and `CrossOver`, are also used by Isotope.

## First setup

1. Open Steam once, let it finish any updates and downloads, then quit it completely.
2. Open Isotope and choose **Home → Set Up Isotope**. Review the Steam app, Wine build, and graphics option shown. Choose **Cancel** if anything looks wrong. If setup isn’t offered, check Home for the reason rather than forcing a manual install.
3. Confirm **Set Up Isotope** and keep Steam closed until it finishes. Setup downloads Steam components and uses a supported [WineHQ Staging 11.18 build](https://github.com/Gcenx/macOS_Wine_builds/releases) if it finds one. Otherwise it downloads Wine to `~/Applications`. macOS may ask for controller permission again.
4. Reopen Steam. For a Windows game, select **Isotope** under **Properties → Compatibility** if it isn’t already in use. Leave **Launch Options** blank for the first try, then press **Play** in Steam. Keep a copy of any custom options you intend to restore.

### If Steam says “Invalid platform”

For installed Windows games that still appear incompatible, Isotope tries to refresh an existing Isotope selection once per library session. It leaves native Mac games, other tools, and explicit opt-outs alone. If the game still won’t launch, reselect **Isotope** under **Properties → Compatibility**. Note whether this changes the Play button when reporting a problem.

Steam normally installs the native version of a game that has a Mac release. To try its Windows version deliberately, enable **Force the use of a specific Steam Play compatibility tool** and select **Isotope**. Switching versions can trigger a new download.

## Graphics and profiles

- **Standard build:** Uses WineHQ’s own graphics. It does not include or download the patched macOS driver needed for shared DXMT. Installing the DXMT layer alone won’t supply that driver. Games that depend on it may not launch.
- **Local development build with the verified driver:** Guided setup also downloads DXMT 0.80. Eligible Direct3D 10/11 games can share one runtime. Automatic selection checks the runtime at launch, respects explicit renderer choices, and falls back to the stock runner if the shared runtime is unavailable. [Driver notes and restrictions](bridge/winemac-dxmt/README.md).
- **Optional settings:** DXVK needs a separately installed plugin. Apple’s D3DMetal is not included. Older DirectX games, DirectX 12, 32-bit games, and third-party launchers need individual testing. Valve Anti-Cheat is unsupported.

Try a game before adding a profile. **Profiles** lets you preview, save, and restore game-specific settings, such as a renderer or audio workaround. **Saving is not activation.** Use **Activate saved profile** to apply reviewed settings to compatible Isotope launchers. Activation doesn’t install a missing renderer. A profile with optimizations removed opts that game out of automatic selection; deleting the entry and activating again restores automatic selection. Profiles describe settings, not scripts. Community profile downloads and automatic sync are not part of this setup.

## Saves and recovery

For supported Steam AutoCloud saves in a linked Documents folder, Isotope checks the Wine link target and the Steam account marker. It checks the Steam file’s size and checksum against the local sync record before restoring a missing copy. A cached record is not proof of what’s currently on the server. Not every game uses AutoCloud.

- **Conflicting copies?** Compare the file, date, and size. Choosing a copy can replace the other version and affect what Steam uploads. If you’re unsure, choose **Cancel** and keep both copies.
- **“Save check stopped the launch”?** Leave the prefix and saves intact. Check `steamapps/compatdata/<AppID>/notproton-run.log` in that Steam library. Don’t delete or rebuild a prefix to get past a save warning.
- **Need the original Steam client back?** With Steam closed and backups verified, review **Home → Repair Steam → Repair**. Confirm **Replace Steam** only if you intend to restore Valve’s app bundle. This does not remove Isotope’s support components or restore saves. **Remove Everything** is a separate, destructive action, not a troubleshooting step.

## Help and credits

[Report an issue](https://github.com/Hypernumeric/Isotope/issues) with the game name and AppID, macOS and Isotope versions, graphics choice, and what happened when you pressed Play. Redact account IDs, paths, and tokens. Don’t upload raw logs, saves, or binaries.

Isotope builds on [NotNotProton](https://github.com/NotNotProtonDev/NotNotProton) by [NotNotProtonDev](https://github.com/NotNotProtonDev), who added support for free Wine builds. The original Steam integration, macOS app, dylib and bridge come from [NotProton](https://github.com/NotProtonNot/NotProton) by [NotProtonNot](https://github.com/NotProtonNot).

Thanks also to [Nat Brown](https://github.com/natbro) for [Kaon](https://github.com/natbro/kaon), mont127 for [Neutron](https://github.com/mont127/Neutron), and [Gio](https://github.com/giodotblue) for early Steam Play work on macOS.

See the [source baseline](BASELINE.md), [license](LICENSE), [notice](NOTICE), and [third-party notices](THIRD_PARTY_NOTICES.md). The main project is GPLv3; component-specific terms apply. Do not distribute the local driver or an app containing it.
