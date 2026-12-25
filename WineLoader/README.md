# WineLoader

The native target embeds `WineLoader.app` in `Peat.app/Contents/Helpers`. Only that helper may request cross-architecture execution. The entitlement and profile are enabled together for a provisioned build. The default local build has neither.

The loader targets macOS 27.0 like the app. It preserves Wine's existing SDK compatibility field (`11.0`) for x18 handling and embeds `wine_info.plist` in `__TEXT,__info_plist` for processes started through a symlink. The app bundle has its own generated Info.plist and edition-specific identifier.

Wine needs the image base and `__PAGEZERO` size at `0x170000000`. The helper uses `-x86_64_layout_emulation` and disables chained fixups because the default linker otherwise ignores the preferred image base. `Scripts/check-bundle.sh` verifies the resulting load commands with `otool`. These checks do not establish that the restricted entitlement is granted.

Wine’s `ntdll` looks up `wine_main_preload_info` with `dlsym` to learn which low addresses the loader reserved. The target exports this symbol explicitly and strips only local symbols when archiving. The bundle check inspects the final executable’s exports. A missing export can cause `wineboot` to stop with `failed to map the shared user data: c0000018` before an environment is created.
