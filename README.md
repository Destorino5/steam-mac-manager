<img src="Resources/AppIcon.png" alt="A piston arm joined to a whole white apple wearing a red tie" width="96" height="96">

# Steam Mac Manager

Steam Mac Manager (SMM) brings Windows compatibility tools into the Mac Steam client. Install the tools in SMM, then choose a version and change settings in each game’s **Properties → Compatibility** page. Launch games from Steam and close SMM while you play.

SMM supports **Protium**, **Hadron**, **Bridgeplay WineCX** and **CrossOver via NotProton**. You can keep multiple runtime versions, pin a game to a working build, follow the latest installed version, export game settings, share local saves between tools, restore earlier saves and recover a whole game prefix.

## Requirements

- An Apple Silicon Mac and the Mac Steam client.
- A Windows version of the game in your Steam library.
- A macOS version supported by your chosen runtime, as listed below.
- Internet access to download runtimes and their Steam components.

Protium, Hadron and Bridgeplay WineCX provide free runtime choices. The CrossOver integration uses your activated CodeWeavers CrossOver or CrossOver Preview app. Game compatibility and performance depend on the runtime.

## Installation

1. Download the **arm64 app ZIP** from the latest release page. Extract the ZIP and drag **Steam Mac Manager.app** into **Applications**. [Download Steam Mac Manager](https://github.com/Destorino5/steam-mac-manager/releases/latest)
2. Open **Steam Mac Manager.app** once. This app is distributed with an ad-hoc signature and requires macOS approval.
3. If macOS blocks opening it, dismiss the alert and open **System Settings → Privacy & Security**. Scroll to **Security** and click **Open Anyway** beside the message about Steam Mac Manager.
4. Authenticate when asked, then confirm **Open**. Only approve the app you downloaded from this repository. [Apple’s instructions for opening downloaded apps](https://support.apple.com/en-gb/102445)

When SMM sets up Steam, macOS may also request **App Management** access. Enable **Steam Mac Manager** under **System Settings → Privacy & Security → App Management**, reopen SMM if requested and retry setup with Steam closed. [Apple’s App Management setting](https://support.apple.com/guide/mac-help/mchl211c911f/mac)

## Add compatibility tools

Open **Runtimes** and add one or more tools. SMM downloads and prepares the selected releases in its own storage. Their standalone launcher apps are optional.

| Tool | Add it in SMM | Requirements and Steam choices |
| --- | --- | --- |
| **Protium** | **Stage Release…** | Releases 0.6.2 and 0.7.0 require macOS 27 or later. Each staged version appears alongside **SMM Protium Latest**. |
| **Hadron** | **Stage Release…** | Releases 0.4.0 and 0.4.1 require macOS 27 or later. Each staged version appears alongside **SMM Hadron Latest**. |
| **Bridgeplay WineCX** | **Manage WineCX…**, then stage an engine | WineCX 11.15 and 11.17 require macOS 26 or later and Rosetta 2. Each enabled engine appears alongside **SMM Bridgeplay WineCX Latest**. |
| **CrossOver via NotProton** | **Add CrossOver App…** and select your activated app | Import requires macOS 15 or later and a supported CrossOver build. FEX and Rosetta have separate choices, with separate stable and Preview channels. **Import Existing Builds** also picks up supported builds already prepared by NotProton. |

**[CrossOver Preview 20261223 for ARM64](https://www.codeweavers.com/preview/download/crossover-preview-arm64-20261223.zip)** (build 27.0.0.41531) is supported through [NotProton 1.3.3](https://github.com/NotProtonNot/NotProton/releases/tag/v1.3.3). Get Preview from the [CodeWeavers Preview Center](https://www.codeweavers.com/preview) and activate it before import. The ARM64 build offers separate FEX and Rosetta choices on macOS 26 or later. Rosetta is also available on macOS 15. The x86 build offers Rosetta. On capable ARM64 builds the FEX panel shows **Graphics → D3DMetal** and **CPU Emulation → Emulation** with Automatic, FEX and CrossArch. SMM installs its own Steam integration. You can leave the standalone NotProton app uninstalled.

**Latest** selects the highest staged or enabled version in that family. CrossOver Preview selects the newest imported preview date for the chosen translator. For example, **SMM CrossOver FEX Preview Latest** follows your imported FEX previews. Pinned games keep their selected build when you add a newer one. Stable FEX choices appear when a supported stable FEX build is available.

## Set up Steam and play

1. Open Steam and sign in if you have just installed it, then fully quit it with **⌘Q**.
2. In SMM, select **Status → Set Up Steam…**. SMM backs up the current Steam launcher and installs its compatibility integration. Approve App Management access if macOS requests it.
3. Open Steam normally. Right-click a game in your Library and choose **Properties → Compatibility**. Enable the per-game compatibility override if Steam shows one, then select an **SMM** tool.
4. Set the options on that page and press **Play**. Each tool shows its own controls. Hadron includes Metal HUD and MetalFX, Protium includes HUD, Retina and controller options, and Bridgeplay and CrossOver provide their own graphics settings.
5. For a game with both Mac and Windows builds, let Steam finish downloading the selected build before launching. Choose **No Compatibility Tool** to return to its native Mac version.

Steam’s **Launch Options** can stay empty unless a game needs specific arguments. SMM applies its compatibility controls through the selected tool.

## Updates

**Status → Steam Mac Manager updates** controls updates to SMM itself. Choose automatic checks, optional automatic downloads and whether to include preview releases. The app menu also offers **Check for SMM Updates…**. Signed updates wait for active SMM operations to finish. Update signing is separate from Apple notarization. The initial macOS approval above still applies.

SMM updates and runtime updates have separate controls. If updated components need registering in Steam, the Status page explains when to quit Steam and sync them. The first upgrade from 0.1.0 requires downloading the new app manually.

**Upgrading from 0.2.0 or 0.3.0** — Let Steam Cloud finish, quit Steam with **⌘Q** and open SMM. Let the tool refresh finish, or choose **Status → Sync Steam Compatibility Tools** if prompted. Under **Runtimes → CrossOver via NotProton**, choose **Update Components** to refresh the launcher or **Add CrossOver App…** to import your activated Preview and prepare components together. Pinned builds remain selectable.

SMM checks upstream releases at startup. Use **Runtimes → Check for Updates** to refresh the list and **Download Updates** to fetch available updates. **Stage Release…** lets you keep selected Hadron and Protium versions side by side.

The **CrossOver via NotProton** card shows the prepared integration version and the latest upstream version. **Prepare Components** obtains compatible NotProton runner files, including before your first CrossOver import. If the latest upstream interface changes, SMM can retain an earlier compatible runner. Import a newly activated CrossOver app to add a CodeWeavers update.

Bridgeplay’s available WineCX engines follow the versions supported by SMM’s Bridgeplay integration. Disabling an engine keeps its local copy available for later reuse.

If new choices are missing from Steam, quit Steam, choose **Status → Sync Steam Compatibility Tools** and reopen Steam. If another tool’s installer has taken over Steam’s integration, run **Set Up Steam…** again.

## Share a game’s compatibility settings

1. In Steam, choose an explicit SMM tool under **Properties → Compatibility** and set the controls you want. Launch the game once to create a prefix. Close it and quit Steam with **⌘Q**.
2. In SMM, open **Prefixes → Game Settings…** beside the game title. Select a Steam account if prompted. Choose **Export Settings…**, review the list and use **Save JSON…**.
3. On the destination Mac, set up SMM and the required runtime. Launch the same game once to make it appear in Prefixes. Quit Steam, open **Game Settings… → Import Settings…** and choose the JSON file.
4. Check the required tool and the changes, including any settings returning to their defaults. Choose **Apply Settings** and reopen Steam.

The file contains the Steam App ID, SMM tool ID, format version and supported per-game overrides. It works with Hadron, Bridgeplay WineCX, Protium and CrossOver. An exact pin requires the matching installed build. A **Latest** choice follows that Mac’s newest matching build. CrossOver Preview, stable, FEX and Rosetta stay distinct. Each Mac keeps its own global defaults.

Steam shares the tool selection across accounts on the same Mac. Launch options are account-specific. The export leaves out account details, paths, custom commands, plugin settings, game files, prefixes and saves. SMM preserves ordinary local arguments and stops if it cannot safely edit a custom command. Original Steam files are backed up under ~/Library/Application Support/Steam Mac Manager/Game Settings Backups/. Keep these backups private.

## Saves and game prefixes

A **prefix** holds a game’s Windows environment, registry, settings and local files. Use **Reveal** to open a prefix in Finder or **Back Up…** to copy it to a folder you choose. Finish Steam Cloud sync and quit the game and Steam before managing these files.

The page groups prefixes by game name from Steam's local manifests. Search by name or app ID and filter by Steam library. The same app in different libraries stays separate. Expand **Archived prefixes** under a game to access its previous copies. Games without an available manifest keep their app ID as the title.

Use **Diagnostics…** on a game, or **Status → Preview Diagnostic Report…**, to review and edit a report before copying or saving it. Reports contain versions, integration health and selected launch outcomes. Personal paths are replaced. Complete logs, save contents and environment variables are excluded, and SMM never uploads a report automatically.

**Local save sharing starts enabled.** Launch the tool with the progress you want first and quit the game normally. SMM transfers recognised local save files to the next managed tool before the game opens. Steam Cloud operates separately and depends on the game.

- **Share From This Tool…** selects the checkpoint to share, including when two existing tools have different progress.
- **Stop Sharing…** leaves independent copies in initialized tools so their progress can diverge.
- **Save History…** lets you inspect, back up and restore local progress.
- **Add Save Folder…** adds a game’s own save directory under its Windows profile’s AppData, Documents or Saved Games.
- **Share local saves across compatibility tools by default** changes the starting behaviour for games following the global setting.

Each game keeps one prefix per tool family. All Protium versions share that game’s Protium prefix, and all Hadron versions share its Hadron prefix. CrossOver FEX and Rosetta share the **Crossover** prefix. HoloCure’s Local and LocalLow save layouts are supported. [Save-location data](https://github.com/mtkennerly/ludusavi-manifest)

### Back up or restore a save

1. Wait for Steam Cloud to sync, close the game and quit Steam. Open **Prefixes**, find the right game and library, then open **Save Sharing → Save History…** on the tool you want to restore to.
2. Choose **Back Up [tool] Save Now** for a manual checkpoint, even if sharing is off. With sharing on, SMM also keeps the previous checkpoint when progress changes between sessions. Identical backups from the same tool are reused.
3. Pick a backup by date and source tool. Use **Open in Finder** to inspect it, or **Restore…** to review its size and destinations. With sharing on, the restored save becomes the shared checkpoint and goes to every existing tool profile for that game in that library. With sharing off, only the selected tool changes.
4. Choose **Restore Save** to replace the tracked save set, including slots changed since the backup. SMM keeps the chosen backup and makes safety copies of different progress first. To undo, restore the safety copy from the same list.

Save History covers recognised local folders and those you add to SMM. Copies are stored in the game’s Steam library and count toward its storage use. Steam Cloud can still sync at launch. If Steam asks which copy to keep, choose the local version to keep your restore. For a separate copy on another drive use **Back Up…** on the prefix row.

### Archive and restore

Choose **Game State → Archive & Start Fresh…** on a live Protium, Hadron, Bridgeplay or Crossover row. SMM archives that prefix with its local saves and runtime records. The next launch creates a fresh Windows environment. Shared saves or Steam Cloud can restore progress to it.

To return to an earlier prefix, quit Steam and choose **Restore Archive…** on its archived row. If a fresh prefix already exists, archive that one first. Both copies remain available to inspect or restore.

For a failed launch, **Game State → Copy Switch Report** identifies the last managed runtime. The Crossover row also provides **Repair CrossOver FEX…** for recognised translator-setting problems.

## Restore your previous Steam setup

Quit Steam and choose **Status → Restore Previous Steam Setup…**. SMM restores the backed-up launcher. You can then open Steam and select the appropriate tool for affected games. Game prefixes, saves and staged runtimes remain on disk.

## Storage management

Open **Storage** to measure cached downloads, runtime versions, game prefixes, shared saves and archived prefixes across connected Steam libraries. Search by game name, app ID, runtime or path. **Removable only** narrows the list to items available for cleanup.

Finish Steam Cloud sync, quit games and Steam, then choose **Move to Trash…** for an item you no longer need. Confirm its name and path. An archived prefix may contain old local saves. SMM keeps active prefixes, shared-save history, a runtime selected by a game or Steam's default, and the version used by each **Latest** choice. CrossOver files shared with NotProton are shown for information and kept in place.

Runtime cleanup refreshes SMM's Steam choices. To remove an old pinned runtime, select another tool for its games in Steam first, quit Steam and refresh Storage. Cached installers can be downloaded again. Finder's **Put Back** can restore a trashed item before you empty the Trash; after restoring a runtime, sync Steam compatibility tools again.

Sizes estimate file contents and skip symbolic-link targets, including Wine's host-drive links. APFS sharing and compression can change the amount actually recovered. **Space is reclaimed only when you empty Finder's Trash.** User-created backups outside SMM's managed folders are not included.

## Build from source

On an Apple Silicon Mac, install Apple’s Command Line Tools for Xcode, Git and CMake. Run `sh scripts/package.sh` from the repository root. The compiled app ZIP and its SHA-256 checksum appear in `dist/`.

A **MacBuildKit.zip** contains the provider and helper build inputs. Extract the entire kit and double-click **Build-for-My-Mac.command**. It runs the included automated checks, compiles the app and selects the finished ZIP in Finder. If macOS blocks the command file, use the same **Privacy & Security → Open Anyway** steps for that file.

## Credits

| Project | Contribution |
| --- | --- |
| [Protium](https://github.com/0xLeathery/protium) | Ethan Hurst (0xLeathery) and contributors provide Protium’s runtime and Steam game launcher. |
| [Hadron](https://github.com/Broyojo/hadron) | David Andrews (Broyojo) and contributors provide Hadron’s runtime and game launcher. |
| [NotProton](https://github.com/NotProtonNot/NotProton) | NotProtonNot and contributors provide the CrossOver game launcher, runtime integration and the upstream Steam compatibility component adapted by SMM. [CrossOver by CodeWeavers](https://www.codeweavers.com/crossover) |
| [Bridgeplay](https://github.com/raymondchins/Bridgeplay) | raymondchins and contributors provide the WineCX integration and launcher. [WineCX](https://github.com/dappermint/winecx-gptk) |
| [Ludusavi Manifest](https://github.com/mtkennerly/ludusavi-manifest) | Matthew Kennerly and PCGamingWiki contributors provide the Windows save-location data. |
| [Sparkle](https://sparkle-project.org/) | Sparkle contributors provide the signed app-update framework used by SMM. |

SMM is an independent project. Steam is a trademark of Valve. Mac and macOS are trademarks of Apple. Corresponding source and notices for bundled components and helpers ship inside the app. [Component notices and build instructions](Provider/NOTICE.md)
