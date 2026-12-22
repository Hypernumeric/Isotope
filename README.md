# Isotope

Isotope helps you play Windows games on a Mac using Steam and free WineHQ builds. **CrossOver is not required.** Set up Isotope once, then keep using Steam to install games, change compatibility settings and press **Play**.

Isotope builds on [NotNotProton](https://github.com/NotNotProtonDev/NotNotProton) by [NotNotProtonDev](https://github.com/NotNotProtonDev), who added support for free Wine builds. The original Steam integration, macOS app, dylib and bridge come from [NotProton](https://github.com/NotProtonNot/NotProton) by [NotProtonNot](https://github.com/NotProtonNot).

**In development, not a public release.** See the [source baseline](BASELINE.md) for the inherited components and paths.

## Trying a game without a profile

In Steam, open **Properties → Compatibility**, choose **Isotope**, leave **Launch Options** blank and press **Play**. A game does not need an entry in a compatibility list. Profiles are optional exceptions for things like a different renderer or a specific audio fix.

The current Isotope tool uses a verified shared DXMT runtime for Direct3D 10/11 on WineHQ Staging 11.18 under Rosetta. It checks for the runtime at launch, respects explicit renderer choices and keeps the stock Wine runner if verification fails. It does not copy an optional graphics plugin or NVIDIA helper DLLs into every new game. An activated profile with optimizations removed keeps the stock path; deleting the row returns the game to automatic selection.

This is a starting point, not a guarantee that a game will run. Older DirectX, DirectX 12, 32-bit games and third-party launchers need separate testing. A successful launch check is not a gameplay result.

## Planned: fixes for the games you play

- **On-demand profiles.** With sync enabled, Isotope will check locally for completed Steam installs and fetch reviewed profiles for those games, not a bundle of every community fix. Cached profiles will work offline.
- **Shared components.** Games that need the same graphics runtime should download it once. A profile can select DXMT or DXVK and request a specific audio workaround without affecting other games.
- **Local editing, with or without an agent.** The app and optional local agents will use the same settings format. Preview changes, keep personal overrides and roll back a profile. Profiles describe allowed settings, not executable scripts.
- **Community review.** Submit a sanitized change for review on GitHub. Only approved, signed versions should reach other players. For example, a Deathwing audio fix could reach another Deathwing player without changing anyone else’s installation.

See the [development issues](https://github.com/Hypernumeric/Isotope/issues). Contributions to the app and community profiles are separate from local preferences.

## Inherited compatibility notes

**NTFS file systems/drivers are not currently supported.**

**Wine and graphics.** The recommended setup uses a free [WineHQ build](https://github.com/Gcenx/macOS_Wine_builds/releases) under Rosetta. Some internal tools, directories and logs retain upstream names such as `CrossOver` and `notproton`. A DXVK profile needs an installed DXVK plugin. Apple’s D3DMetal is not included.

**Games with a Mac version.** Steam normally installs the native version. To try the Windows version, enable **Force the use of a specific Steam Play compatibility tool** in the game’s Compatibility settings and choose **Isotope**. Switching versions can trigger a download.

**Valve Anti-Cheat is not supported.** Proton itself does not support VAC in Valve titles; Valve ships native Linux ports instead. VAC titles will launch in Insecure Mode and will not allow matchmaking. 

Please read NOTICE and THIRD_PARTY_NOTICES.md for license information.

## Acknowledgments

Thanks also to [Nat Brown](https://github.com/natbro) for [Kaon](https://github.com/natbro/kaon), mont127 for [Neutron](https://github.com/mont127/Neutron), and [Gio](https://github.com/giodotblue) for early Steam Play work on macOS.

## Developer notes

The app lives in `app`, the core integration in `dylib`, and Valve-derived components in `lsteamclient` and `steam-shim`. See [LICENSE](LICENSE), [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md) for GPLv3 and component-specific terms.
