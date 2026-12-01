# Steam Mac Manager

Play Windows Steam games on an Apple Silicon Mac and choose a runtime in each game’s **Properties → Compatibility** page. Protium, Hadron and Bridgeplay WineCX provide free runtime choices. Import an activated CrossOver or CrossOver Preview app in SMM to add separate FEX and Rosetta choices. SMM can be closed while you play.

## Set up Steam

1. Download the Apple Silicon ZIP from [testing releases](https://github.com/Destorino5/steam-mac-manager/releases), extract **Steam Mac Manager.app** and open it. Protium 0.6.2 and 0.7.0 and Hadron 0.4.x require macOS 27. Testing builds are ad-hoc signed. You can also build locally with Apple’s command-line tools, Git, CMake and `sh scripts/package.sh`.
2. In **Runtimes**, choose **Bridgeplay → Manage WineCX…** for WineCX, or use **Stage Release…** on the Protium or Hadron card. SMM verifies the upstream disk image, stages the signed app and fetches the matching Steam files from Valve. If you quit during a mount, choose the same release again. For CrossOver, choose **Runtimes → CrossOver via NotProton → Add CrossOver App…** and select the activated app. If NotProton already prepared the build, choose **Import Existing Builds**. SMM verifies the build and fetches its runner components directly.
3. Quit Steam with **⌘Q**. Choose **Status → Set Up Steam…**. SMM backs up your Steam launcher and installs its compatibility component. macOS may request App Management access. Open Steam normally, then choose a tool under the game’s **Properties → Compatibility**. Enable the per-game override if prompted.

## Runtimes and settings

| Family | Pin | Latest |
| --- | --- | --- |
| Protium | Exact staged release from 0.6.2 onward | Highest staged version number |
| Hadron | Exact staged build | Highest staged release version |
| Bridgeplay WineCX | Enabled WineCX 11.15 or 11.17 | Highest enabled WineCX version |
| CrossOver FEX Preview | Exact FEX build and preview date | Newest deployed FEX preview date |
| CrossOver Rosetta Preview | Exact Rosetta build and preview date | Newest deployed Rosetta preview date |
| CrossOver stable | Version within its translator | Highest deployed stable version within its translator |

Stable FEX entries appear when a supported stable FEX deployment is available. A new staged Hadron enters Steam’s menu after restart. Quit Steam before importing a CrossOver build. An active SMM setup publishes new choices automatically. If a stock installer previously took over Steam, use **Status → Set Up Steam…** once after importing. SMM uses a private launcher for each licensed deployment. On the Hadron panel, the HUD, MetalFX, vertical sync and scrolling controls write per-game settings. The Protium panel offers the Metal HUD, Retina resolution, the experimental Steam overlay, synchronization, FEX disk cache, controller input and process statistics. SMM stages Protium’s signed app intact and uses its bundled Python to obtain Valve’s Windows client files. Open Steam normally. An existing standalone Protium guard can independently change Steam’s mappings.

**CrossOver via NotProton** credits NotProtonNot and contributors for the game launcher and runtime integration. SMM checks the latest stable release at startup, on **Check for Updates** and when preparing a CrossOver import. **Download Updates** applies compatible component updates to existing CrossOver choices. **Prepare Components** also works before importing a build. The box shows the component version prepared or in use alongside the latest upstream version.

If an upstream release changes the required native bridge, supported Wine patches or the game launch interface, SMM tries earlier compatible releases and identifies the version it kept. A previously verified selection can be reused offline. SMM updates its private launcher and support files. Steam’s SMM settings panel and supported CodeWeavers build definitions are delivered with SMM releases. [NotProton project](https://github.com/NotProtonNot/NotProton)

**Bridgeplay WineCX** requires macOS 26 or later, Apple Silicon and Rosetta 2. Quit Steam, choose **Runtimes → Bridgeplay → Manage WineCX…** and stage an engine. The first stage downloads about 461 MB for WineCX plus renderer and Valve files. SMM prepares the free engines pinned by Bridgeplay 0.7.73. The Compatibility panel offers graphics backend, Metal HUD and Retina settings. Disabling an engine parks it for offline reuse. Disabling the last engine removes its Steam choices. [Bridgeplay project](https://github.com/raymondchins/Bridgeplay)

## Prefix management and recovery

**Prefixes → Game State → Copy Switch Report** shows which build last ran for a game. Managed Hadron uses `steamapps/compatdata/<appID>/smm-hadron/pfx` in the game’s Steam library. Bridgeplay uses `smm-bridgeplay/pfx` and Protium uses `smm-protium/pfx` in the same game directory. The **Crossover** row covers FEX and Rosetta at `pfx`. Use **Prefixes** to reveal or back up a prefix with the game and Steam closed.

**Local save sharing** is on by default. Launch the tool with the progress you want first. A game with a single existing checkpoint can start in any managed tool. Each subsequent tool receives the most recent checkpoint before the game opens. CrossOver FEX and Rosetta use the same prefix. Protium, Hadron and Bridgeplay each retain their own prefix and regular save files. HoloCure uses the same local checkpoint across managed tools when sharing is enabled. The game’s Steam Cloud status is independent of this feature.

In **Prefixes**, turn **Share local saves across compatibility tools by default** on or off. A game’s **Save Sharing → Stop Sharing…** keeps an independent copy in every initialized tool. Use **Share From This Tool…** to resume from a particular checkpoint or opt in while the global default is off. On any live prefix, **Save Sharing → Reveal Previous Saves** lists this game’s saved copies, including earlier HoloCure sharing archives. Choose **Open in Finder** to inspect a copy. When there are no copies, SMM says so. The bundled Windows-profile save catalog covers 15,285 Steam app IDs. For another title, use **Add Save Folder…** to select its own folder under AppData, Documents or Saved Games. [Save-location data from Ludusavi and PCGamingWiki](https://github.com/mtkennerly/ludusavi-manifest)

HoloCure can have Steam Cloud folders in both AppData/Local and AppData/LocalLow. SMM uses the complete save from Local when it contains progress, and recognizes older prefixes whose only progress is in LocalLow. The Switch Report shows which folder each tool uses. Steam keeps its own Auto-Cloud markers.

For a CrossOver FEX translator failure, **Repair CrossOver FEX…** can restore matching registry settings from the local template. **Crossover → Game State → Archive & Start Fresh…** retains the old prefix and its local saves. The managed FEX runner checks the known affected selectors before launch.

**Status → Restore Previous Steam Setup…** restores the backed-up Steam launcher and stock declarations. The manager retains game data, staged builds and earlier registration backups. After restoring, select the appropriate tool for affected games in Steam.

## Releases and source

Each release includes a [Mac acceptance checklist](releases/v0.1.0-alpha.16.md). [Feature research and test history](https://github.com/Destorino5/steam-mac-manager/tree/feature/research-notproton-hadron/research) are retained on their own branch. SMM’s bundled compatibility component is adapted from the open-source NotProton integration. Its corresponding source and notices ship inside the app. [Component credits and build instructions](Provider/NOTICE.md)
