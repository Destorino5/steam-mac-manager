<img src="Resources/AppIcon.png" alt="A piston arm joined to a whole white apple wearing a red tie" width="96" height="96">

# Steam Mac Manager

Steam Mac Manager (SMM) lets you install Windows compatibility tools on an Apple Silicon Mac and choose one for each game in your existing Steam library. Set up the tools once in SMM. After that, pick a version, change graphics settings and press **Play** in Steam. You can close SMM while playing.

The project brings Protium, Hadron, Bridgeplay WineCX and CrossOver via NotProton into the same Steam menu. You can pin a working build for one game, try a newer one for another, and carry local saves between them. A compatible runtime and an available Windows build of the game are required. Game support varies by runtime.

## Install and open SMM

1. Install the Mac Steam client, sign in and open it once. Quit Steam with **⌘Q**.
2. For a packaged release, download the **arm64.zip** asset, extract **Steam Mac Manager.app**, drag it to **Applications**, and open it. For a **MacBuildKit.zip** test build, extract the whole folder and double-click **Build-for-My-Mac.command**. The kit uses Apple’s Command Line Tools for Xcode, runs the save tests, then builds and reveals the app in Finder. Put the finished app in **Applications** and open that copy for setup. [GitHub releases](https://github.com/Destorino5/steam-mac-manager/releases)
3. **Allow the current testing build in macOS.** It is ad-hoc signed. If macOS says it cannot verify the developer, dismiss the alert after the first attempted open. Open **System Settings → Privacy & Security**, scroll to **Security**, and choose **Open Anyway** for the SMM item you just tried to open. Authenticate and confirm **Open**. With the build kit, the named item may be **Build-for-My-Mac.command**. Use this exception only for the expected download. [Apple’s first-open instructions](https://support.apple.com/en-gb/102445)

## Choose your tools

Open **Runtimes** and add at least one of the following. Staging downloads and prepares a release for Steam. The free tools work independently. You can use SMM’s entries without installing the standalone launchers or running their Steam setup.

| Tool | How to add it | What appears in Steam |
| --- | --- | --- |
| **Protium** | Choose **Stage Release…** and select a version. The tested 0.6.2 and 0.7.0 builds require macOS 27 or later. | One entry per staged release, plus **SMM Protium Latest**. |
| **Hadron** | Choose **Stage Release…** and select a version. The tested 0.4.0 and 0.4.1 builds require macOS 27 or later. | One entry per staged build, plus **SMM Hadron Latest**. |
| **Bridgeplay WineCX** | Choose **Manage WineCX…** and stage WineCX 11.15 or 11.17. Requires macOS 26 or later and Rosetta 2. | One entry per enabled WineCX version, plus **SMM Bridgeplay WineCX Latest**. A disabled engine can be enabled again from its local copy. |
| **CrossOver via NotProton** | Choose **Add CrossOver App…** and select your activated CodeWeavers CrossOver or CrossOver Preview app. **Import Existing Builds** picks up supported builds already prepared by NotProton. SMM’s importer requires macOS 15 or later. | Separate **FEX** and **Rosetta** entries for each available build. Stable and Preview each have their own **Latest** within each translator. A stable FEX choice appears when a supported stable FEX build is available. |

**Latest** uses the highest staged or enabled version in that family. CrossOver Preview uses the newest deployed preview date for that translator. For example, **SMM CrossOver FEX Preview Latest** follows the FEX previews you have imported. A pinned game keeps its selected build when you add another.

## Set up Steam and play

1. With Steam fully quit, select **Status → Set Up Steam…**. SMM backs up Steam’s current launcher and installs the component that supplies the compatibility menu and per-game settings.
2. macOS may ask for permission to modify Steam. Open **System Settings → Privacy & Security → App Management** and allow **Steam Mac Manager**. Reopen SMM if prompted, keep Steam closed, and retry setup. This permission is separate from the first-open approval above. [Apple’s App Management setting](https://support.apple.com/guide/mac-help/mchl211c911f/mac)
3. Open Steam normally. In your Library, right-click a game and select **Properties → Compatibility**. Enable the per-game compatibility override if Steam shows one. Pick an **SMM** entry, for example **SMM Hadron 0.4.1**. For games with both Mac and Windows builds, let Steam finish downloading the selected build.
4. Set the options shown for that tool on the same page, close Properties and press **Play**. Hadron exposes Metal HUD, MetalFX, vertical sync and scrolling controls. Protium includes HUD, Retina resolution, controller input and synchronization. Bridgeplay and CrossOver expose their own graphics options. Leave Steam’s **Launch Options** empty unless the game needs its own arguments.
5. To return to a game’s native Mac build, select **No Compatibility Tool** where available and let Steam finish updating. Other games keep their own choices.

### Update or restore the integration

SMM checks upstream releases at startup. Use **Runtimes → Check for Updates** to check again and **Download Updates** for available updates. Use **Stage Release…** to keep particular Hadron or Protium versions side by side. Bridgeplay’s managed engines follow the versions supported by SMM’s Bridgeplay integration. For a purchased CrossOver update, import the newly activated app.

The **CrossOver via NotProton** card shows the prepared component version and latest upstream release. **Prepare Components** downloads the newest compatible NotProton runner and support files, including before the first import. SMM can retain an earlier compatible runner when the newest upstream release changes its interface. [NotProton integration](https://github.com/NotProtonNot/NotProton)

If new entries are missing, quit Steam, open **Status → Sync Steam Compatibility Tools** and restart Steam. If a standalone installer has taken over the Steam integration, use **Set Up Steam…** again. To go back to your previous Steam launcher, quit Steam and choose **Status → Restore Previous Steam Setup…**. Staged tools, game prefixes and saves stay on disk.

## Manage saves and prefixes

A **prefix** is a game’s Windows environment, including its registry, settings and local files. In **Prefixes**, find the game’s numeric Steam app ID. **Reveal** opens its location in Finder. **Back Up…** copies the prefix to a folder you choose. Finish any Steam Cloud sync and quit the game and Steam before managing its files.

**Share saves across tools.** Sharing starts enabled. First launch the tool that has the progress you want and quit the game normally. SMM hands recognised save files to the next managed tool before the game opens. Steam Cloud sync is separate and depends on the game. If two tools already have different saves, choose **Save Sharing → Share From This Tool…** on the row with the progress you want. **Reveal Previous Saves** lists copies kept during handover. HoloCure supports both its Local and LocalLow save layouts.

**Keep independent saves.** Choose **Save Sharing → Stop Sharing…** for that game. Each initialized tool receives a physical copy and future progress can diverge. **Share From This Tool…** resumes sharing. To change the starting behaviour for other games, toggle **Share local saves across compatibility tools by default**. For an unrecognised save location, use **Add Save Folder…** to choose the game’s folder under the Windows profile’s AppData, Documents or Saved Games. [Save-location catalog](https://github.com/mtkennerly/ludusavi-manifest)

**Start fresh or undo a reset.** On the live **Hadron**, **Protium**, **Bridgeplay** or **Crossover** row, choose **Game State → Archive & Start Fresh…**. SMM keeps that game’s prefix, local saves and runtime records in its Steam library. The next launch with that family creates a fresh Windows environment. Shared progress or Steam Cloud can return saves to it. To undo the reset, quit Steam and choose **Restore Archive…** on the matching archived row. If you have already launched the fresh prefix, archive that one first so both copies are available. **Reveal** lets you inspect either archive.

Each game has one managed prefix per family in its own Steam library. All Hadron versions use `smm-hadron/pfx`, Protium versions use `smm-protium/pfx`, and Bridgeplay engines use `smm-bridgeplay/pfx`. CrossOver FEX and Rosetta both use `pfx`, so archiving the **Crossover** row affects both. Staged runtime versions and game installation files are separate. For a failed launch, **Game State → Copy Switch Report** identifies the last managed tool. The Crossover row also provides **Repair CrossOver FEX…** for recognised translator settings.

## Credits and source

| Project | Contribution |
| --- | --- |
| [Protium](https://github.com/0xLeathery/protium) | Ethan Hurst (0xLeathery) and contributors provide Protium’s runtime and Steam game launcher. |
| [Hadron](https://github.com/Broyojo/hadron) | David Andrews (Broyojo) and contributors provide Hadron’s runtime and game launcher. |
| [NotProton](https://github.com/NotProtonNot/NotProton) | NotProtonNot and contributors provide the CrossOver game launcher, runtime integration and the upstream Steam compatibility component adapted by SMM. [CrossOver by CodeWeavers](https://www.codeweavers.com/crossover) |
| [Bridgeplay](https://github.com/raymondchins/Bridgeplay) | raymondchins and contributors provide the WineCX integration and launcher. [WineCX](https://github.com/dappermint/winecx-gptk) |
| [Ludusavi Manifest](https://github.com/mtkennerly/ludusavi-manifest) | Matthew Kennerly and PCGamingWiki contributors provide the Windows save-location data. |

SMM is an independent project. Steam is a trademark of Valve. Mac and macOS are trademarks of Apple. Corresponding source and notices for the bundled compatibility component and helpers ship inside the app. [Component notices and build instructions](Provider/NOTICE.md)

To build from a checkout on an Apple Silicon Mac, install Apple’s Command Line Tools, Git and CMake, then run `sh scripts/package.sh` from the repository root. The app ZIP and its SHA-256 checksum appear in `dist/`. Each test version includes its own Mac checklist. [Release checklists](releases/) · [Feature research and test history](https://github.com/Destorino5/steam-mac-manager/tree/feature/research-notproton-hadron/research)
