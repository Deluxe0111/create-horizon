# ShulkDS / Starling import experiment

This branch packages the existing pinned Create 0.9.0 native mixins without changing the original Horizon or Mixins revisions. It is **not yet a ShulkDS-compatible compiled port**.

ShulkDS v1.0.5's Android importer classifies ZIP archives by their root `horizon-native.json`, not by the `.starling` suffix alone. It stores a native mod as `horizon-native-mods/create.hnmod`. Create already embeds its own public content and fallback textures in the native source. The package therefore does not need a separately enabled content-only mod.

## Build / install

- Run `python3 tools/check_distribution.py` then `python3 tools/package_starling.py` (Python 3.11+).
- Download either the `.starling` or the identical `.hnmod` from the fork's Actions artifact or experimental prerelease. Do not install both.
- On Android, open the file with ShulkDS. Alternatively copy the `.hnmod` to `/sdcard/ShulkDS/horizon-native-mods/create.hnmod` if using shared storage.
- In Options > Mods, check whether Create is listed and whether Compile is available. A successful import is not a successful compile. Do not load an existing world with an experimental build; use a disposable world.
- ShulkDS's inherited compiler calls Starling's build service with the APK version. There is no evidence that service can build a ShulkDS-specific client, and a stock Starling library may lose ShulkDS functionality. Do not select a stock Starling build as a substitute. If compile fails, capture the error so the next step can target ShulkDS itself.

## References

- [ShulkDS v1.0.5 importer](https://github.com/NaiSenshin/ShulkDS/blob/v1.0.5/crates/horizon-client/src/import.rs)
- [Native archive validation](https://github.com/NaiSenshin/ShulkDS/blob/v1.0.5/crates/horizon-mods/src/index/native.rs)
- [Native compile path](https://github.com/NaiSenshin/ShulkDS/blob/v1.0.5/crates/horizon-client/src/game/native_builds.rs)
