# Android renderer compositing tests

Run from the Loom root on Linux or Windows with Rust 1.100.0 and a headless WGPU adapter.

```sh
cargo +1.100.0 test --locked --manifest-path Devkit/android/test/compositing/Cargo.toml -j 2 -- --test-threads=1
```

The test binary compiles Android's Rust Stage and renderer directly. It reads back an offscreen `Rgba8Unorm` texture with an opaque white clear. The group transparency test samples a white area and a green backdrop through the transparent portion of the group. The fallback test exercises a rejected multiply capture followed by one replay through the drawing ABI.

For software Vulkan on Linux, set `WGPU_BACKEND=vulkan` and point `VK_DRIVER_FILES` to the installed lavapipe ICD JSON. Adapter initialization errors fail the test. `--test pacing` needs no adapter: it checks when the Android window may draw. Android SDK, device and emulator coverage belong to the Android build and smoke tests.
