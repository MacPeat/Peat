# Helper provenance

## Zstandard

PeatKit links [libzstd](https://github.com/facebook/zstd) through Swift Package Manager to decompress MetalVulkan archives without an external tool. The [BSD license](../Packages/PeatKit/Sources/PeatKit/Resources/zstd-license.txt) ships in the PeatKit resource bundle.

## cabextract

The native `cabextract` target builds the CAB reader and the required subset of libmspack from [cabextract 1.11](https://www.cabextract.org.uk/cabextract-1.11.tar.gz). The archive was retrieved from the [upstream Highball mirror](https://github.com/gauthierpiarrette/highball/releases/download/engine-components/cabextract-1.11.tar.gz). Its SHA-256 is `b5546db1155e4c718ff3d4b278573604f30dd64c3c5bfd4657cd089b823a3ac6`. The checked-in `config.h` is the macOS configure output. See [COPYING](cabextract/COPYING) and [AUTHORS](cabextract/AUTHORS).

The app embeds this executable in `Contents/Helpers` and its license in `Contents/Resources`. Winetricks also uses the small `Resources/tools/lipo` script on Macs without developer tools.

## Windows tools

`Windows/EpicGamesLauncher.exe` and `Windows/highball-discord-bridge.exe` are Wine-side resources. They were built with MinGW-w64 GCC 14.2.0 from [peat-runtimes at 8fe4788](https://github.com/MacPeat/peat-runtimes/tree/8fe47889304cb1c71386a2be314758702983d85d/components/windows). See the [source license](https://github.com/MacPeat/peat-runtimes/blob/8fe47889304cb1c71386a2be314758702983d85d/components/LICENSE).

To update them, run `components/windows/build.sh` in that checkout, compare the emitted SHA-256 hashes, and update the two resources, source revision and `PackageResourcesTests` together. Xcode copies the files without invoking a cross-compiler. The optional Discord test probe is excluded from the app.
