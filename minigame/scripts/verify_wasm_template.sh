#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "Usage: minigame/scripts/verify_wasm_template.sh <template.zip|template-directory> [provenance.json]" >&2
    exit 2
fi

for command_name in brotli jq node sha256sum unzip wasm-validate xxd; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required validation command: $command_name" >&2
        exit 1
    fi
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CONTRACT="${REPO_ROOT}/minigame/contract.json"
if [ ! -s "$CONTRACT" ]; then
    echo "Missing minigame contract: $CONTRACT" >&2
    exit 1
fi

EXPECTED_GODOT_VERSION="$(jq -er '.godot.version' "$CONTRACT")"
EXPECTED_BASE_COMMIT="$(jq -er '.godot.commit' "$CONTRACT")"
EXPECTED_EMSCRIPTEN="$(jq -er '.toolchain.emscriptenVersion' "$CONTRACT")"
EXPECTED_TEMPLATE_ID="$(jq -er '.templateId' "$CONTRACT")"
EXPECTED_SCHEMA="$(jq -er '.templateSchema' "$CONTRACT")"
EXPECTED_REVISION="$(jq -er '.revision' "$CONTRACT")"
EXPECTED_BRIDGE_ABI="$(jq -er '.bridgeAbi' "$CONTRACT")"
EXPECTED_STARTUP_ABI="$(jq -er '.startupAbi' "$CONTRACT")"
EXPECTED_POLICY_SCHEMA="$(jq -er '.policySchema' "$CONTRACT")"
EXPECTED_SCONS_VERSION="$(jq -er '.toolchain.sconsVersion' "$CONTRACT")"
EXPECTED_UPSTREAM_NAME="$(jq -er '.toolchain.upstreamPlugin.name' "$CONTRACT")"
EXPECTED_UPSTREAM_VERSION="$(jq -er '.toolchain.upstreamPlugin.version' "$CONTRACT")"
EXPECTED_UPSTREAM_COMMIT="$(jq -er '.toolchain.upstreamPlugin.commit' "$CONTRACT")"

INPUT_PATH="$1"
PROVENANCE_PATH="${2:-}"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

if [ -d "$INPUT_PATH" ]; then
    PACKAGE_DIR="$INPUT_PATH"
else
    unzip -q "$INPUT_PATH" -d "$TEMP_DIR/package"
    PACKAGE_DIR="$TEMP_DIR/package"
fi

if [ -n "$(find "$PACKAGE_DIR" -type l -print -quit)" ]; then
    echo "Template bundle must not contain symbolic links" >&2
    exit 1
fi

EXPECTED_FILES="$(printf '%s\n' \
    GODOT_COPYRIGHT.txt godot.js godot.wasm.br template.json version.txt | LC_ALL=C sort)"
ACTUAL_FILES="$(
    cd "$PACKAGE_DIR"
    find . -type f -print | sed 's#^\./##' | LC_ALL=C sort
)"
if [ "$ACTUAL_FILES" != "$EXPECTED_FILES" ]; then
    echo "Template bundle must contain exactly the five contract files" >&2
    echo "Expected:" >&2
    printf '%s\n' "$EXPECTED_FILES" >&2
    echo "Actual:" >&2
    printf '%s\n' "${ACTUAL_FILES:-<none>}" >&2
    exit 1
fi

for required in template.json version.txt godot.js godot.wasm.br GODOT_COPYRIGHT.txt; do
    if [ ! -s "${PACKAGE_DIR}/${required}" ]; then
        echo "Template bundle is missing or has an empty $required" >&2
        exit 1
    fi
done

jq -e \
    --arg expected_godot_version "$EXPECTED_GODOT_VERSION" \
    --arg expected_base_commit "$EXPECTED_BASE_COMMIT" \
    --arg expected_emscripten "$EXPECTED_EMSCRIPTEN" \
    --arg expected_template_id "$EXPECTED_TEMPLATE_ID" \
    --arg expected_scons_version "$EXPECTED_SCONS_VERSION" \
    --arg expected_upstream_name "$EXPECTED_UPSTREAM_NAME" \
    --arg expected_upstream_version "$EXPECTED_UPSTREAM_VERSION" \
    --arg expected_upstream_commit "$EXPECTED_UPSTREAM_COMMIT" \
    --argjson expected_schema "$EXPECTED_SCHEMA" \
    --argjson expected_revision "$EXPECTED_REVISION" \
    --argjson expected_bridge_abi "$EXPECTED_BRIDGE_ABI" \
    --argjson expected_startup_abi "$EXPECTED_STARTUP_ABI" \
    --argjson expected_policy_schema "$EXPECTED_POLICY_SCHEMA" \
    '
      (.schema == $expected_schema) and
      (.godot.version == $expected_godot_version) and
      (.godot.commit | type == "string" and test("^[0-9a-f]{40}$")) and
      (.godot.editorCommits == null or (.godot.editorCommits | type == "array"
        and all(.[]; type == "string" and test("^[0-9a-f]{40}$")))) and
      ((.godot.commit == $expected_base_commit) or
        ((.godot.editorCommits // []) | index($expected_base_commit) != null)) and
      (.emscriptenVersion == $expected_emscripten) and
      (.revision == $expected_revision) and
      (.bridgeAbi == $expected_bridge_abi) and
      (.profile == "2d_full") and
      (.target == "release") and
      (.features.simd == false) and
      (.features.threads == false) and
      (.features.wasmExceptions == false) and
      (.artifacts["godot.js"].sha256 | type == "string" and test("^[0-9a-f]{64}$")) and
      (.artifacts["godot.wasm.br"].sha256 | type == "string" and test("^[0-9a-f]{64}$")) and
      (.minigameStartup.schema == 1) and
      (.minigameStartup.templateId == $expected_template_id) and
      (.minigameStartup.flavor == "release" or .minigameStartup.flavor == "trace") and
      (.minigameStartup.sourceCommit == .godot.commit) and
      (.minigameStartup.sourceTreeState == "clean" or .minigameStartup.sourceTreeState == "dirty") and
      (.minigameStartup.baseCommit == $expected_base_commit) and
      (.minigameStartup.startupAbi == $expected_startup_abi) and
      (.minigameStartup.policySchema == $expected_policy_schema) and
      (.minigameStartup.disable3d == true) and
      (if .minigameStartup.flavor == "trace" then
         .minigameStartup.trace.startup == true and .minigameStartup.trace.deep == true
       else
         .minigameStartup.trace.startup == false and .minigameStartup.trace.deep == false
       end) and
      (.minigameStartup.upstreamPlugin.name == $expected_upstream_name) and
      (.minigameStartup.upstreamPlugin.version == $expected_upstream_version) and
      (.minigameStartup.upstreamPlugin.commit == $expected_upstream_commit) and
      (.minigameStartup.toolchain.sconsVersion == $expected_scons_version)
    ' "${PACKAGE_DIR}/template.json" >/dev/null

MANIFEST_VERSION="$(jq -r '.godot.version' "${PACKAGE_DIR}/template.json")"
FILE_VERSION="$(
    tr '-' '.' < "${PACKAGE_DIR}/version.txt" \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
)"
if [ "$MANIFEST_VERSION" != "$FILE_VERSION" ]; then
    echo "template.json and version.txt disagree" >&2
    exit 1
fi

sha256_file() {
    sha256sum "$1" | cut -d' ' -f1
}

for artifact in godot.js godot.wasm.br; do
    expected="$(jq -r --arg artifact "$artifact" '.artifacts[$artifact].sha256' "${PACKAGE_DIR}/template.json")"
    actual="$(sha256_file "${PACKAGE_DIR}/${artifact}")"
    if [ "$expected" != "$actual" ]; then
        echo "Checksum mismatch for $artifact" >&2
        exit 1
    fi
done

node --check "${PACKAGE_DIR}/godot.js"
if ! grep -qF "Engine.prototype['copyToFS'] = Engine.prototype.copyToFS;" "${PACKAGE_DIR}/godot.js"; then
    echo "godot.js does not contain the Godot Engine wrapper" >&2
    exit 1
fi
if ! grep -qF 'GodotJSWrapper' "${PACKAGE_DIR}/godot.js"; then
    echo "godot.js is missing GodotJSWrapper" >&2
    exit 1
fi
if grep -qF 'cancelStartup' "${PACKAGE_DIR}/godot.js"; then
    echo "godot.js unexpectedly contains the staged startup cancellation entry point" >&2
    exit 1
fi

brotli --decompress --force --output="${TEMP_DIR}/godot.wasm" "${PACKAGE_DIR}/godot.wasm.br"
if [ "$(xxd -p -l 4 "${TEMP_DIR}/godot.wasm")" != "0061736d" ]; then
    echo "Decompressed artifact is not a WebAssembly module" >&2
    exit 1
fi
wasm-validate --disable-simd "${TEMP_DIR}/godot.wasm"

node - "${TEMP_DIR}/godot.wasm" "${PACKAGE_DIR}/godot.js" "${PACKAGE_DIR}/template.json" <<'NODE'
const { readFileSync } = require('node:fs');
const wasmBytes = readFileSync(process.argv[2]);
const wasm = new WebAssembly.Module(wasmBytes);
const engine = readFileSync(process.argv[3], 'utf8');
const manifest = JSON.parse(readFileSync(process.argv[4], 'utf8'));

const functionImports = new Set(WebAssembly.Module.imports(wasm)
    .filter(({ kind }) => kind === 'function')
    .map(({ name }) => name));
const requiredImports = ['godot_js_wrapper_interface_get', 'godot_js_wrapper_create_cb'];
const missingImports = requiredImports.filter((name) => {
    const keys = [...engine.matchAll(new RegExp(`(?<=[{,])([A-Za-z0-9_$]+):_${name}(?=[,}])`, 'g'))]
        .map((match) => match[1]);
    return keys.length !== 1 || !functionImports.has(keys[0]);
});
if (missingImports.length > 0) {
    console.error(`godot.wasm is missing JavaScriptBridge imports: ${missingImports.join(', ')}`);
    process.exitCode = 1;
}

const requiredExports = [
    'godot_minigame_startup_abi_version',
    'godot_minigame_startup_policy_schema_version',
    'godot_minigame_startup_policy_bits',
    'godot_minigame_startup_prepare',
    'godot_minigame_startup_status',
    'godot_minigame_startup_stage',
    'godot_minigame_startup_dispose',
];
const forbiddenExports = [
    'godot_minigame_startup_cancel',
];
const exportNames = new Set(WebAssembly.Module.exports(wasm)
    .filter(({ kind }) => kind === 'function')
    .map(({ name }) => name));
const missingExports = requiredExports.filter((name) => {
    const matches = [...engine.matchAll(
        new RegExp(`Module\\["_${name}"\\]=wasmExports\\["([^"]+)"\\]`, 'g'),
    )];
    return matches.length !== 1 || !exportNames.has(matches[0][1]);
});
if (missingExports.length > 0) {
    console.error(`godot.wasm is missing startup ABI exports: ${missingExports.join(', ')}`);
    process.exitCode = 1;
}
const unexpectedExports = forbiddenExports.filter((name) => exportNames.has(name));
if (unexpectedExports.length > 0) {
    console.error(`godot.wasm contains removed startup ABI exports: ${unexpectedExports.join(', ')}`);
    process.exitCode = 1;
}
const missingBindings = requiredExports.filter((name) => !engine.includes(name));
if (missingBindings.length > 0) {
    console.error(`godot.js is missing startup ABI bindings: ${missingBindings.join(', ')}`);
    process.exitCode = 1;
}

const hasTrace = wasmBytes.includes(Buffer.from('minigame-startup-trace'));
const expectsTrace = manifest.minigameStartup.flavor === 'trace';
if (hasTrace !== expectsTrace) {
    console.error(`trace marker mismatch: expected ${expectsTrace}, found ${hasTrace}`);
    process.exitCode = 1;
}
NODE

if [ -n "$PROVENANCE_PATH" ]; then
    jq -e \
        --arg template_id "$EXPECTED_TEMPLATE_ID" \
        --arg flavor "$(jq -r '.minigameStartup.flavor' "${PACKAGE_DIR}/template.json")" \
        --arg source_commit "$(jq -r '.godot.commit' "${PACKAGE_DIR}/template.json")" \
        --arg tree_state "$(jq -r '.minigameStartup.sourceTreeState' "${PACKAGE_DIR}/template.json")" \
        --arg base_commit "$EXPECTED_BASE_COMMIT" \
        --arg upstream_version "$EXPECTED_UPSTREAM_VERSION" \
        --arg upstream_commit "$EXPECTED_UPSTREAM_COMMIT" \
        --arg emscripten "$EXPECTED_EMSCRIPTEN" \
        --argjson bridge_abi "$EXPECTED_BRIDGE_ABI" \
        --argjson startup_abi "$EXPECTED_STARTUP_ABI" \
        --argjson policy_schema "$EXPECTED_POLICY_SCHEMA" \
        '
          (.schema == 1) and
          (.templateId == $template_id) and
          (.flavor == $flavor) and
          (.source.commit == $source_commit) and
          (.source.treeState == $tree_state) and
          (.source.baseCommit == $base_commit) and
          (.upstreamPlugin.version == $upstream_version) and
          (.upstreamPlugin.commit == $upstream_commit) and
          (.toolchain.emscriptenVersion == $emscripten) and
          (.build.bridgeAbi == $bridge_abi) and
          (.build.startupAbi == $startup_abi) and
          (.build.policySchema == $policy_schema)
        ' "$PROVENANCE_PATH" >/dev/null

    PROVENANCE_JS_SHA="$(jq -r '.artifacts["godot.js"].sha256' "$PROVENANCE_PATH")"
    PROVENANCE_WASM_SHA="$(jq -r '.artifacts["godot.wasm.br"].sha256' "$PROVENANCE_PATH")"
    if [ "$PROVENANCE_JS_SHA" != "$(sha256_file "${PACKAGE_DIR}/godot.js")" ] \
        || [ "$PROVENANCE_WASM_SHA" != "$(sha256_file "${PACKAGE_DIR}/godot.wasm.br")" ]; then
        echo "Provenance artifact hashes disagree with template.json" >&2
        exit 1
    fi
    if [ -f "$INPUT_PATH" ]; then
        ACTUAL_BUNDLE_SHA="$(sha256_file "$INPUT_PATH")"
        PROVENANCE_BUNDLE_SHA="$(jq -r '.artifacts.bundle.sha256' "$PROVENANCE_PATH")"
        if [ "$ACTUAL_BUNDLE_SHA" != "$PROVENANCE_BUNDLE_SHA" ]; then
            echo "Provenance bundle hash does not match $INPUT_PATH" >&2
            exit 1
        fi
    fi
fi

echo "Template bundle is valid: Godot ${MANIFEST_VERSION}, startup ABI ${EXPECTED_STARTUP_ABI}"
