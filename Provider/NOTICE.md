# Steam Mac Manager compatibility component

This component adapts the NotProton 1.2.9 Steam integration for the SMM inventory and Hadron settings. NotProton contributors provide the original integration and CrossOver launcher script under GPLv3. The SMM changes to those components are distributed under GPLv3. The bundled archive contains the corresponding source in its buildable, modified form, the changes and the build script. The unmodified dependencies retain their notices, including cJSON (MIT) and Dobby (Apache 2.0).

The source archive includes the pinned Steam client profiles. From its extracted directory on an Apple Silicon Mac, run `CMAKE_POLICY_VERSION_MINIMUM=3.5 make dobby` and `make dylib` to rebuild the compatibility component. Source revisions and preparation commands are in `smm/scripts/prepare-provider.sh`.

[NotProton source](https://github.com/NotProtonNot/NotProton/tree/04117c3f4e9fff86aeefe72949266a8b1fbe73cb) · [Dobby source](https://github.com/jmpews/Dobby/tree/5dfc8546954ce3b3198132ab13fddb89ee92cdd7)

CrossOverImporter uses the licensed runner, bridge, verification and Valve package routines from the same NotProton revision under GPLv3. Its corresponding source is in `Contents/Resources/CrossOverImporter-source.tar.gz`. Extract the archive and run `xcrun swiftc -swift-version 5 -enable-bare-slash-regex -O -parse-as-library -target arm64-apple-macos15.0 selected/*.swift -o CrossOverImporter` on an Apple Silicon Mac. SMM downloads the separately published public resource package at import time. The private runner includes `crossover-prefix.patch` for prefix recovery when the upstream GUI is unavailable.
