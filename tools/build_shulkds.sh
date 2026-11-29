#!/usr/bin/env bash
# Independent ShulkDS build; based on Starling's MIT native_build.sh staging approach.
# Only a disposable checkout is transformed. No official APK or signing key is changed.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source="$root/shulkds-source"
baseline="$root/create-baseline"
stage="$root/shulkds-stage"
work="$root/shulkds-work"
out="$root/out"
mkdir -p "$work/source" "$work/mods" "$out"
test "$(git -C "$source" rev-parse HEAD)" = "$SHULKDS_REV"
test "$(git -C "$baseline" rev-parse HEAD)" = "$CREATE_REV"
test "$(git -C "$root/mixins-tool" rev-parse HEAD)" = "$MIXINS_REV"
git -C "$source" archive HEAD | tar -x -C "$work/source"
find "$work/source" -type l -delete
printf '%s\n' "$SHULKDS_REV" > "$work/source/.horizon-revision"
cp -r "$baseline/mixins/create" "$work/mods/create"
manifest=crates/horizon-android/Cargo.toml
lib_line='path = "../horizon-client/src/android_lib.rs"'
grep -qxF "$lib_line" "$work/source/$manifest"
sed -i 's|^path = "../horizon-client/src/android_lib.rs"$|path = "plan-stub.rs"|' "$work/source/$manifest"
: > "$work/source/crates/horizon-android/plan-stub.rs"
lib_attr='#![cfg_attr(not(target_os = "android"), forbid(unsafe_code))]'
grep -vxF "$lib_attr" "$work/source/crates/horizon-client/src/lib.rs" > "$work/lib.rs"
cp "$work/lib.rs" "$work/source/crates/horizon-client/src/lib.rs"
sed -i -E "s|^horizon_revision = \"[0-9a-f]*\"|horizon_revision = \"$SHULKDS_REV\"|" "$work/mods/create/horizon-mixin.toml"
# Route original asset overlays through the shared content loader (startup and reload).
# The older stage_pack injection cannot wrap ShulkDS's closure-bearing root expression.
python3 - "$work" <<'PY'
import pathlib, re, sys, tomllib
work = pathlib.Path(sys.argv[1])
manifest = work / "mods/create/horizon-mixin.toml"
old = manifest.read_text()
blocks = re.split(r"(?m)(?=^\[\[)", old)
removed = []
kept = []
for block in blocks:
    match = re.search(r'^id\s*=\s*"(local-assets(?:-reload)?)"', block, re.M)
    if match:
        removed.append(match.group(1))
    else:
        kept.append(block)
assert sorted(removed) == ["local-assets", "local-assets-reload"], removed
manifest.write_text("".join(kept))
# Confirm no accidental deletion of unrelated injection tables.
assert len(tomllib.loads(old)["injection"]) - len(tomllib.loads(manifest.read_text())["injection"]) == 2
PY
# Android's shared storage rejects the file-lock operation used by Create.
# Keep its lock in the app's private directory; content remains in the normal mods folder.
# New worlds should use the current enabled registry mods rather than the last world's set.
python3 - "$work" <<'PY'
import pathlib, sys
work = pathlib.Path(sys.argv[1])
def edit(path, old, new):
    s = path.read_text()
    assert s.count(old) == 1, (str(path), old, s.count(old))
    path.write_text(s.replace(old, new, 1))
assets = work / "mods/create/assets/src/lib.rs"
edit(assets,
    'pub fn bundled_content(game_dir: &Path, bytes: &[u8]) -> io::Result<PathBuf> {',
    '''pub fn bundled_content(game_dir: &Path, bytes: &[u8]) -> io::Result<PathBuf> {
    bundled_content_with_lock(game_dir, &game_dir.join(".horizon-cache/create-content"), bytes)
}
pub fn bundled_content_with_lock(game_dir: &Path, lock_dir: &Path, bytes: &[u8]) -> io::Result<PathBuf> {''')
edit(assets, 'let cache = game_dir.join(".horizon-cache/create-content");', 'let cache = lock_dir;')
runtime = work / "mods/create/runtime.rs"
edit(runtime, '''create_assets::bundled_content(
            &Game::game_dir(),
            horizon_client::native_data!''', '''create_assets::bundled_content_with_lock(
            &Game::game_dir(),
            &horizon_client::logging::private_home().join(".horizon-cache/create-content"),
            horizon_client::native_data!''')
game = work / "source/crates/horizon-client/src/game.rs"
edit(game, '''let chosen = create
                .and_then(|o| o.mods.as_ref())
                .filter(|chosen| **chosen != running);''', '''let default_mods: std::collections::BTreeSet<String> =
                horizon_mods::find(&Self::game_dir().join(horizon_client::mod_list::DIR))
                    .iter()
                    .filter_map(|path| horizon_mods::Package::read(path).ok())
                    .filter(|package| package.manifest.capabilities.contains(&horizon_mods::Capability::Registries))
                    .map(|package| package.manifest.id)
                    .filter(|id| self.settings.mods.enabled.contains(id))
                    .collect();
            let chosen = create
                .and_then(|o| o.mods.as_ref())
                .or(Some(&default_mods))
                .filter(|chosen| **chosen != running);
            log::info!("ShulkDS Create: new world {folder}; enabled registry mods {default_mods:?}; running {running:?}; requested {chosen:?}");''')
# Pin the requested set across a restart, including a deferred creation.
edit(game, 'options: create.cloned().unwrap_or_default(),', '''options: {
                            let mut options = create.cloned().unwrap_or_default();
                            options.mods = Some(chosen.clone());
                            options
                        },''')
PY
python3 "$source/packaging/android/native_mod_adapt.py" "$work/source" "$work/mods"
python3 - "$work" "$out" <<'PY'
import json, pathlib, sys, tomllib
work, out = map(pathlib.Path, sys.argv[1:])
manifest = tomllib.loads((work / "mods/create/horizon-mixin.toml").read_text())
hooks = {x["name"]: x["version"] for x in json.loads((work / "source/crates/horizon-client/native-hooks.json").read_text())["hooks"]}
required = {x["hook"]: x["hook_version"] for x in manifest["injection"] if "hook" in x}
missing = {n: v for n, v in required.items() if hooks.get(n) != v}
report = {"required": required, "missing_or_mismatched": missing}
(out / "hooks.json").write_text(json.dumps(report, indent=2))
if missing:
    raise SystemExit(f"Unsupported named hooks: {missing}")
PY
cargo build --locked --manifest-path "$root/mixins-tool/Cargo.toml" -p horizon-mixins-cli
# Refresh only the disposable source's dependency lock, preserving existing versions where possible.
cp "$work/source/Cargo.lock" "$out/upstream-Cargo.lock"
cargo fetch --manifest-path "$work/source/Cargo.toml"
cp "$work/source/Cargo.lock" "$out/staged-Cargo.lock"
cargo fetch --locked --offline --manifest-path "$work/source/Cargo.toml"
# Mixins 0.6 expects the named-hook catalog at the workspace root.
cp "$work/source/crates/horizon-client/native-hooks.json" "$work/source/native-hooks.json"
"$root/mixins-tool/target/debug/horizon-mixins" apply --workspace "$work/source" --mods "$work/mods" --out "$stage"
# Apply the shared resource overlay at a normal Rust function boundary after mixin staging.
# Preserve the HEAD content-registration injection in the renamed implementation.
python3 - "$stage" <<'PY'
import pathlib, re, sys
stage = pathlib.Path(sys.argv[1])
path = stage / "crates/horizon-client/src/game/mods.rs"
text = path.read_text()
pattern = r"pub\(super\)\s+fn\s+content_root\s*\("
wrapper = """pub(super) fn content_root(
    root: &std::path::Path,
    enabled: &std::collections::BTreeSet<String>,
    dev: &[std::path::PathBuf],
    registries: Option<&std::collections::BTreeSet<String>>,
    on_note: &mut dyn FnMut(ContentNote),
) -> std::path::PathBuf {
    let root = content_root_create_inner(root, enabled, dev, registries, on_note);
    super::create_port::asset_root(root)
}

fn content_root_create_inner("""
text, count = re.subn(pattern, lambda _: wrapper, text)
assert count == 1, "Expected one ShulkDS content_root definition"
path.write_text(text)
PY
git -C "$source" show "HEAD:$manifest" > "$stage/$manifest"
rm -f "$stage/crates/horizon-android/plan-stub.rs"
export HORIZON_ANDROID_BUILD_COMMIT="$SHULKDS_REV"
# A separate debug-signed app avoids replacing the official app or its save folder.
# Upstream ships the normal icon set, but its --dev packager expects a separate set.
# Reuse the tracked icons rather than changing the app ID or signing configuration.
icons="$stage/packaging/icons"
if [ ! -d "$icons/shulkds-dev" ]; then
  cp -a "$icons/shulkds" "$icons/shulkds-dev"
fi
for density in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  for icon in ic_launcher.png ic_launcher_foreground.png; do
    test -s "$icons/shulkds-dev/mipmap-$density/$icon"
  done
done
# Separate native compilation from packaging; retain the compiled library as a
# diagnostic artifact if a later packaging step fails (not an installable APK).
(cd "$stage" && python3 packaging/android/build_apk.py --abi arm64-v8a --profile fast --library-only)
cp "$stage/target/android/libhorizon_android.so" "$out/libhorizon_android.so"
(cd "$stage" && python3 packaging/android/build_apk.py --abi arm64-v8a --profile fast --dev --no-build)
cp "$stage"/target/android/shulkds-dev-*-arm64-v8a.apk "$out/"
# The older source's content needs to be available to the normal registry loader.
python3 - "$baseline/content" "$out/create-0.5.0-content.starling" <<'PY'
import pathlib, sys, zipfile
root, target = map(pathlib.Path, sys.argv[1:])
assert (root / "horizon-mod.toml").is_file()
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root)
        if path.is_file() and (rel.as_posix() == "horizon-mod.toml" or rel.parts[0] in ("assets", "data")):
            z.write(path, rel.as_posix())
PY
(cd "$out" && sha256sum *.apk *.starling > SHA256SUMS.txt)
