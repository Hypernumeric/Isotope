# Isotope

Isotope is a macOS project for playing Windows games through Steam with free WineHQ builds. **CrossOver is not required.** Our goal is to keep the app lightweight and bring in compatible changes from NotProton’s `main` branch regularly without losing WineHQ support.

Isotope builds on [NotNotProton](https://github.com/NotNotProtonDev/NotNotProton) by [NotNotProtonDev](https://github.com/NotNotProtonDev), who added support for free Wine builds. The original Steam integration, macOS app, dylib and bridge come from [NotProton](https://github.com/NotProtonNot/NotProton) by [NotProtonNot](https://github.com/NotProtonNot).

**Development status:** [The source baseline](BASELINE.md) preserves our tested launcher changes, including bounded logs and game-specific runtime selection. It is not yet a standalone Isotope release. The existing app and runtime paths still use inherited names.

## Planned: fixes for the games you play

- **On-demand profiles.** With sync enabled, Isotope will check locally for completed Steam installs and fetch reviewed profiles for those games, not a bundle of every community fix. Cached profiles will work offline.
- **Shared components.** Games that need the same graphics runtime should download it once. A profile can select DXMT or DXVK and request a specific audio workaround without affecting other games.
- **Local editing, with or without an agent.** The app and optional local agents will use the same settings format. Preview changes, keep personal overrides and roll back a profile. Profiles describe allowed settings, not executable scripts.
- **Community review.** Submit a sanitized change for review on GitHub. Only approved, signed versions should reach other players. For example, a Deathwing audio fix could reach another Deathwing player without changing anyone else’s installation.

See the [development issues](https://github.com/Hypernumeric/Isotope/issues). Contributions to the app and community profiles are separate from local preferences.

## Inherited compatibility notes

**NTFS file systems/drivers are not currently supported.**

**This fork runs on free software.** No CrossOver license is involved: the Status pane offers every build this fork pins and unpacks the one you pick into `~/Applications`, where NotNotProton treats it like a CrossOver copy. That is [Gcenx](https://github.com/Gcenx/macOS_Wine_builds/releases)'s WineHQ 11.16, 11.17 and 11.18 in both devel and staging, WineHQ Staging 11.9, and CrossOver 26.3 compiled from CodeWeavers' open source tree by the [Barrel](https://github.com/MrTuNNe/Barrel) project; the older pins, 11.15 and its staging pair among them, sit under *Older builds*. Each is hash pinned on its loader and on both arches of its ntdll, and they appear in Steam's per-game Compatibility list as `WineHQ 11.18`, `WineHQ Staging 11.18`, `CrossOver 26.3 (FOSS)` and so on, so the same game can be given a different Wine, the way Proton builds are chosen per game.

These builds are x86_64, so they run under Rosetta; the FEX tools remain CrossOver only. The bridge is compiled against WineHQ 11.15, so 11.15 and 11.15 staging share its ABI; the other builds are on either side of that one and should be treated as experimental until they have been played on.

**Graphics backends are not bundled.** A Wine build carries no Direct3D translation layer of its own, so DX9-11 falls back to Wine's own wined3d through OpenGL and DX12 goes through vkd3d and MoltenVK. A game's properties page in Steam lists the DX layers found in `~/Library/Application Support/notproton/plugins/` under Developer, where they are switched per prefix. The Status pane fetches DXVK and DXMT into that folder; D3DMetal is Apple's, so it comes from your own Game Porting Toolkit download.

If a game has a native macOS version as well as a Windows one, Steam will download the macOS version. To override this behavior, right click on the game, select Properties, select Compatibility. Enable 'Force the use of a specific Steam Play compatibility tool'. Select whichever compatibility tool you want to use, a CrossOver build or one of the WineHQ builds. That will make Steam download the Windows version. Unchecking the 'Force the use...' box or selecting 'No Compatibility Tool' in the drop down list will revert to the macOS version of the game, with the specifics there varying based on your Steam version.

**Valve Anti-Cheat is not supported.** Proton itself does not support VAC in Valve titles; Valve ships native Linux ports instead. VAC titles will launch in Insecure Mode and will not allow matchmaking. 

Please read NOTICE and THIRD_PARTY_NOTICES.md for license information.

## Acknowledgments

Thanks also to [Nat Brown](https://github.com/natbro) for [Kaon](https://github.com/natbro/kaon), mont127 for [Neutron](https://github.com/mont127/Neutron), and [Gio](https://github.com/giodotblue) for early Steam Play work on macOS.

## Developer notes

The app lives in `app`, the core integration in `dylib`, and Valve-derived components in `lsteamclient` and `steam-shim`. See [LICENSE](LICENSE), [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md) for GPLv3 and component-specific terms.
