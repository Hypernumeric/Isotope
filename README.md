# Isotope

Play Windows games from your Steam library on a Mac. Isotope sets up free WineHQ and adds a compatibility tool to Steam. You still install and play games in Steam.

**[Download Isotope 1.2.3 Beta 1 for macOS (.dmg)](https://github.com/Hypernumeric/Isotope/releases/download/v1.2.3-beta.1/Isotope-1.2.3-beta.1.dmg)** · [SHA-256 checksum](https://github.com/Hypernumeric/Isotope/releases/download/v1.2.3-beta.1/Isotope-1.2.3-beta.1.dmg.sha256)

You need an **Apple silicon Mac running macOS 15 or later**, Rosetta, and [Steam for Mac](https://store.steampowered.com/about/). You don’t need Terminal, Xcode, a separate Wine installation, or a paid CrossOver license.

> **Before setup:** Isotope modifies and re-signs `Steam.app` when you confirm setup. Back up Steam, your compatibility settings, Wine prefixes (the Windows environments for your games), and saves, including any in Documents. Don’t install over another tool that modifies Steam.

## Install Isotope

1. Open `Isotope-1.2.3-beta.1.dmg`, drag **Isotope** into **Applications**, then eject the disk image. GitHub’s **Source code** archives aren’t installers.
2. Open Steam, let updates and downloads finish, then quit Steam completely.
3. Open **Isotope** from Applications. This beta is ad hoc signed and **not notarized by Apple**. If macOS blocks it, see [Apple’s guidance](https://support.apple.com/en-us/102445). Don’t disable Gatekeeper or ignore a damage or malware warning.
4. Choose **Home → Set Up Isotope**. Review the Steam location and graphics settings. If anything looks wrong, choose **Cancel**.
5. Confirm **Set Up Isotope** and keep Steam closed until setup finishes. Isotope downloads the Steam components and uses WineHQ Staging 11.18 if it finds a supported copy. Otherwise it downloads Wine for you.

## Play a Windows game

1. Reopen Steam. In your Library, right-click the game and choose **Properties → Compatibility**.
2. If Isotope isn’t already selected, enable **Force the use of a specific Steam Play compatibility tool** and choose **Isotope**.
3. Leave **Launch Options** blank for the first try. Save a copy of any existing options before changing them. Install the game in Steam if needed, then press **Play**.

**“Invalid platform”?** Reselect **Isotope** under **Properties → Compatibility**, even if it already appears selected. For games with a native Mac version, only force Isotope if you want the Windows version. Switching versions can trigger a new download.

## Troubleshooting

- **Set Up Isotope isn’t available?** Check the message on Home. Make sure Steam is closed and up to date. If another tool has modified Steam, stop rather than forcing setup or deleting files by name.
- **A game won’t start?** Check the graphics limits below and try without a custom profile. [Report an issue](https://github.com/Hypernumeric/Isotope/issues) with the game name, AppID, macOS version, graphics setting, and what happened when you pressed Play. Don’t post account details, raw logs, saves, or binaries.

## Graphics and profiles

- **Public beta:** Uses WineHQ’s own graphics. It does not include or download the patched macOS driver needed for shared DXMT. Installing the DXMT layer alone won’t supply that driver. Games that depend on it may not launch.
- **Local development build with the verified driver:** Guided setup also downloads DXMT 0.80. Eligible Direct3D 10/11 games can share one runtime. Automatic selection checks the runtime at launch, respects explicit renderer choices, and falls back to the stock runner if the shared runtime is unavailable. [Driver notes and restrictions](https://github.com/Hypernumeric/Isotope/blob/v1.2.3-beta.1/bridge/winemac-dxmt/README.md).
- **Optional settings:** DXVK needs a separately installed plugin. Apple’s D3DMetal is not included. Older DirectX games, DirectX 12, 32-bit games, and third-party launchers need individual testing. Valve Anti-Cheat and NTFS game libraries are unsupported.

Try a game before adding a profile. **Profiles** lets you preview, save, and restore game-specific settings, such as a renderer or audio workaround. **Saving is not activation.** Use **Activate saved profile** to apply reviewed settings to compatible Isotope launchers. Activation doesn’t install a missing renderer. A profile with optimizations removed opts that game out of automatic selection; deleting the entry and activating again restores automatic selection. Profiles describe settings, not scripts. Community profile downloads and automatic sync are not part of this setup.

## Saves and recovery

For supported Steam AutoCloud saves in a linked Documents folder, Isotope checks the Wine link target and the Steam account marker. It checks the Steam file’s size and checksum against the local sync record before restoring a missing copy. A cached record is not proof of what’s currently on the server. Not every game uses AutoCloud.

- **Conflicting copies?** Compare the file, date, and size. Choosing a copy can replace the other version and affect what Steam uploads. If you’re unsure, choose **Cancel** and keep both copies.
- **“Save check stopped the launch”?** Leave the prefix and saves intact. Check `steamapps/compatdata/<AppID>/notproton-run.log` in that Steam library. Don’t delete or rebuild a prefix to get past a save warning.
- **Repair Steam:** Quit Steam and verify your backups. In Isotope, choose **Home → Repair Steam → Repair**. Confirm **Replace Steam** to restore Valve’s app bundle. This doesn’t remove Isotope’s support files or restore saves.
- **Uninstall Isotope:** Quit Steam and back up your data first. In **Home**, click **Remove** beside **Remove Everything**. Read the confirmation message before choosing **Remove Everything**. This removes the integration and compatibility tool, not your Windows games or Steam Play prefixes. Don’t use it to troubleshoot a save problem.

## Developers and credits

These instructions describe the [published beta](https://github.com/Hypernumeric/Isotope/releases/tag/v1.2.3-beta.1). The `main` branch is an earlier source baseline. To build this release, use the [tagged source](https://github.com/Hypernumeric/Isotope/tree/v1.2.3-beta.1) and its [build and verification instructions](https://github.com/Hypernumeric/Isotope/blob/v1.2.3-beta.1/CONTRIBUTING.md).

Isotope builds on [NotNotProton](https://github.com/NotNotProtonDev/NotNotProton) by [NotNotProtonDev](https://github.com/NotNotProtonDev), who added support for free Wine builds. The original Steam integration, macOS app, dylib and bridge come from [NotProton](https://github.com/NotProtonNot/NotProton) by [NotProtonNot](https://github.com/NotProtonNot).

Thanks also to [Nat Brown](https://github.com/natbro) for [Kaon](https://github.com/natbro/kaon), mont127 for [Neutron](https://github.com/mont127/Neutron), and [Gio](https://github.com/giodotblue) for early Steam Play work on macOS.

See the [source baseline](BASELINE.md), [license](LICENSE), [notice](NOTICE), and [third-party notices](https://github.com/Hypernumeric/Isotope/blob/v1.2.3-beta.1/THIRD_PARTY_NOTICES.md). The main project is GPLv3; component-specific terms apply. Do not distribute the local driver or an app containing it. Isotope is not affiliated with or endorsed by Valve.
