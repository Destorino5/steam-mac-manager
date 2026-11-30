# Steam Mac Manager

Choose a Windows runtime in the Mac Steam client and configure each game in **Properties → Compatibility**. Steam Mac Manager uses NotProton's Steam integration for the settings page and registers a separately named Hadron tool. The manager can be closed during play.

## First testing build

The Apple Silicon prototype targets NotProton 1.2.9 and Hadron 0.4.1. Hadron requires macOS 27 or later. Download the arm64 app ZIP from the [testing releases](https://github.com/Destorino5/steam-mac-manager/releases). Extract the app and open it. This testing build is ad-hoc signed. If macOS requires Developer ID verification, you can build the same commit locally with Apple's command-line tools using `sh scripts/package.sh`; the ZIP is in `dist/`.

1. Install the upstream apps into `/Applications` or your user's `Applications` folder. **Runtimes** can check official GitHub releases and download verified packages for NotProton, Hadron, Bridgeplay and Protium. Use Finder for initial app installation. Once Hadron is registered, its managed Steam runtime can be updated separately in Runtimes. NotProton, Bridgeplay and Protium have package download controls.
2. Quit Steam with **⌘Q**. If **Status → Steam settings provider** shows Hadron or a changed integration, use **Open NotProton**. In NotProton, use its **Install**, **Update** or **Repair** action for the Steam integration. Enable the CrossOver variants you want there. Return to the manager and click **Refresh local status**. Choose **Register Hadron** once the provider reads **NotProton**. A clean setup may download Hadron's required Steam files from Valve.
3. Reopen Steam. On a test game choose **Properties → Compatibility → Force the use of a specific Steam Play compatibility tool**. Select **SMM Hadron Latest** or a versioned Hadron entry. Its controls appear under **Developer**. Select an installed SMM CrossOver entry to see the controls for its translator. The Status window verifies files on disk. The release checklist verifies what Steam displays and what the game actually uses.

### Per-game tool selection in Steam

With Steam closed, choose **Status → Sync Steam Compatibility Tools** once. In each game’s **Properties → Compatibility**, choose **SMM Hadron** or **SMM CrossOver** followed by the release or **Latest**. Pins retain the exact staged or deployed build. Hadron Latest follows the highest staged version. CrossOver keeps FEX and Rosetta independent, with a dated Preview series and a numerically versioned stable series for each. Stable FEX appears when an eligible deployment exists. The manager can be closed while playing.

After changing a CrossOver runner in NotProton, sync again to publish new pins and refresh per-build panel metadata. A previously pinned entry reports an unavailable build if its package was removed. To remove all per-game entries, change the affected games’ selections in Steam, quit Steam, then use **Status → Remove Choices…**. A new stock runner can require one Steam start and quit before sync. Two Rosetta packages with the same public date can coexist. The additional entry identifies its upstream build. [Expected dropdown and per-game tests](releases/v0.1.0-alpha.8.md)

### Updating managed Hadron

**Runtimes → Hadron → Stage Release…** downloads an official Hadron disk image and prepares a versioned copy with its Steam client files. Staging can run during play. If you quit the manager during a mount, reopen it and choose the same **Stage Release…** version. It checks the cached download, resumes from the matching read-only volume when available, and retries a busy attachment with a verified private copy. Previously staged releases remain available while the manager prepares another version. Once per-game tools are enabled, a completed stage adds its pin for Steam’s next startup and is eligible for **SMM Hadron Latest**. For games still using the earlier **Hadron (Steam Mac Manager)** choice, **Set Legacy Hadron Build…** and **Roll Back to…** control that shared legacy entry. The manager can be closed during play.

**Prefixes → Game State → Copy Switch Report** includes the most recent managed Hadron build launched for that game. The runtime copies use separate support folders under Steam Mac Manager/Hadron/Builds and share Hadron’s user games.conf. Settings selected in Steam still belong to the existing managed entry. [Mac upgrade and rollback checklist](releases/v0.1.0-alpha.7.md)

### Prefixes and removal

The managed Hadron tool creates a separate Windows prefix at `steamapps/compatdata/<appID>/smm-hadron/pfx` in the game's Steam library. NotProton and existing stock tools keep their original location. Existing Hadron progress may therefore appear only under the default prefix. Use a disposable save for the first switch and the Steam Cloud test. Progress for games that save inside their Windows profile can differ between the two prefixes.

**Prefixes** can reveal either directory or make a backup with the game and Steam closed. Each backup is a new folder. To remove the per-game entries, switch affected games to another tool, quit Steam and choose **Status → Remove Choices…**. To remove the earlier shared Hadron entry as well, choose **Earlier managed Steam entries → Remove Registration**. The shared settings descriptor is removed when both registrations have gone. To return the panel itself to stock Hadron, run Hadron's own **Repair** after removal.

### HoloCure save sharing

If HoloCure (2420510) opens in managed Hadron with an empty profile, keep the CrossOver save. After Steam finishes syncing, quit the game and Steam. Choose **Prefixes → App 2420510 · Default → Game State → Share HoloCure Save with Hadron…**. The manager backs up the original game folders and connects Hadron to the current Default save. You can close the manager, launch from Steam and switch tools as usual. This shares progress locally on this Mac.

**Stop Sharing HoloCure Save…** gives each engine an independent copy of the current progress. The original backups are in the game's Steam library under `steamapps/compatdata/smm-default-archives/2420510/HoloCure-…`. A backup of the managed Hadron prefix also includes an independent save. Archiving Default while sharing keeps the current progress in Hadron. **Copy Switch Report** shows the save sizes, fingerprints and sharing state.

### CrossOver FEX recovery

If a game stops launching under stock CrossOver FEX, **Prefixes → Default → Game State → Copy Switch Report** shows the translators selected by Default, managed Hadron, the local CrossOver template and the latest complete archive. After quitting Steam, **Repair CrossOver FEX…** can correct the two known translator values in place when both installed DLLs match the local template. It saves the original Wine registry and retains the rest of the prefix. **Archive Default & Start Fresh** remains available for a full recovery. It retains the old prefix and known NotProton records in `steamapps/compatdata/smm-default-archives/<appID>`. Local-only saves stay in their original prefix.

For a recurring failure, quit Steam and open **Status → Earlier managed Steam entries → CrossOver options supplied by NotProton → Register FEX Entry** next to the affected build. Reopen Steam and select the CrossOver FEX entry ending in **(Steam Mac Manager)** for that game. It checks the existing Default prefix before both the installer helper and the game, then delegates to the installed NotProton runner with the original launch options. You can close the manager. Steam's original CrossOver FEX and Rosetta choices remain available. For removal, select another tool for affected games, quit Steam and use **Remove…** alongside this entry.

## Releases and research

Each version has its own [Mac acceptance checklist](releases/v0.1.0-alpha.8.md). Builds require a checklist matching `VERSION`. The CI job tests the launcher, NotProton's released settings parser, registration and prefix handling before producing an arm64 app. Long-form research and live test reports are retained on the [feature research branch](https://github.com/Destorino5/steam-mac-manager/tree/feature/research-notproton-hadron/research). Use the release tag to reproduce a testing build.
