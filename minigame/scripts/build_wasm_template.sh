#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CONTRACT="${REPO_ROOT}/minigame/contract.json"
FLAVOR="${1:-release}"
DEFAULT_OUTPUT_ROOT="${REPO_ROOT}/.cache/minigame-template/output"
OUTPUT_DIR="${2:-${MINIGAME_OUTPUT_ROOT:-${DEFAULT_OUTPUT_ROOT}}/${FLAVOR}}"
BUILD_ROOT="${MINIGAME_BUILD_ROOT:-${REPO_ROOT}/.cache/minigame-template/build}"

if [ "$FLAVOR" != "release" ] && [ "$FLAVOR" != "trace" ]; then
    echo "Template flavor must be release or trace: $FLAVOR" >&2
    exit 2
fi

if [ ! -s "$CONTRACT" ]; then
    echo "Missing minigame contract: $CONTRACT" >&2
    exit 1
fi

if ! command -v emcc >/dev/null 2>&1 && [ -n "${MINIGAME_EMSDK_DIR:-}" ]; then
    if [ ! -f "${MINIGAME_EMSDK_DIR}/emsdk_env.sh" ]; then
        echo "MINIGAME_EMSDK_DIR does not contain emsdk_env.sh: ${MINIGAME_EMSDK_DIR}" >&2
        exit 1
    fi
    # shellcheck disable=SC1091
    source "${MINIGAME_EMSDK_DIR}/emsdk_env.sh" >/dev/null
fi

for command_name in git python3 scons emcc brotli jq node sha256sum zip unzip wasm-validate xxd; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 1
    fi
done

GODOT_TAG="$(jq -er '.godot.tag' "$CONTRACT")"
GODOT_VERSION="$(jq -er '.godot.version' "$CONTRACT")"
BASE_COMMIT="$(jq -er '.godot.commit' "$CONTRACT")"
EMSDK_VERSION="$(jq -er '.toolchain.emscriptenVersion' "$CONTRACT")"
SCONS_VERSION="$(jq -er '.toolchain.sconsVersion' "$CONTRACT")"
UPSTREAM_NAME="$(jq -er '.toolchain.upstreamPlugin.name' "$CONTRACT")"
UPSTREAM_VERSION="$(jq -er '.toolchain.upstreamPlugin.version' "$CONTRACT")"
UPSTREAM_COMMIT="$(jq -er '.toolchain.upstreamPlugin.commit' "$CONTRACT")"
TEMPLATE_ID="$(jq -er '.templateId' "$CONTRACT")"
TEMPLATE_SCHEMA="$(jq -er '.templateSchema' "$CONTRACT")"
BRIDGE_ABI="$(jq -er '.bridgeAbi' "$CONTRACT")"
STARTUP_ABI="$(jq -er '.startupAbi' "$CONTRACT")"
POLICY_SCHEMA="$(jq -er '.policySchema' "$CONTRACT")"
TEMPLATE_REVISION="$(jq -er '.revision' "$CONTRACT")"
PROFILE="$(jq -er '.profile' "$CONTRACT")"
TARGET="$(jq -er '.target' "$CONTRACT")"
DISABLE_3D="$(jq -er '.build.disable3d' "$CONTRACT")"

ACTUAL_EMCC_VERSION="$(emcc --version | sed -nE '1s/.*\) ([0-9][0-9A-Za-z.-]*).*/\1/p')"
if [ "$ACTUAL_EMCC_VERSION" != "$EMSDK_VERSION" ]; then
    echo "Emscripten mismatch: expected $EMSDK_VERSION, found ${ACTUAL_EMCC_VERSION:-unknown}" >&2
    exit 1
fi

ACTUAL_SCONS_VERSION="$(scons --version 2>/dev/null | sed -nE 's/^[[:space:]]*SCons: v([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' | head -1)"
if [ "$ACTUAL_SCONS_VERSION" != "$SCONS_VERSION" ]; then
    echo "SCons mismatch: expected $SCONS_VERSION, found ${ACTUAL_SCONS_VERSION:-unknown}" >&2
    exit 1
fi

cd "$REPO_ROOT"
SOURCE_COMMIT="$(git rev-parse HEAD)"
if ! git merge-base --is-ancestor "$BASE_COMMIT" "$SOURCE_COMMIT"; then
    echo "Current commit is not based on Godot ${GODOT_TAG} (${BASE_COMMIT}): ${SOURCE_COMMIT}" >&2
    exit 1
fi

SOURCE_TREE_STATE="clean"
if [ -n "$(git status --porcelain --untracked-files=all)" ]; then
    SOURCE_TREE_STATE="dirty"
fi
if [ "${MINIGAME_REQUIRE_CLEAN:-0}" = "1" ] && [ "$SOURCE_TREE_STATE" != "clean" ]; then
    echo "Refusing to package a dirty source tree for a release build" >&2
    git status --short >&2
    exit 1
fi

mkdir -p "$BUILD_ROOT" "$OUTPUT_DIR"

DETECT_PY="${REPO_ROOT}/platform/web/detect.py"
DETECT_BACKUP=""
PACKAGE_DIR=""

restore_detect() {
    if [ -n "$DETECT_BACKUP" ] && [ -f "$DETECT_BACKUP" ]; then
        cp -p "$DETECT_BACKUP" "$DETECT_PY"
        rm -f "$DETECT_BACKUP"
        DETECT_BACKUP=""
    fi
}

cleanup() {
    status=$?
    restore_detect
    if [ -n "$PACKAGE_DIR" ] && [ -d "$PACKAGE_DIR" ]; then
        rm -rf "$PACKAGE_DIR"
    fi
    exit "$status"
}
trap cleanup EXIT

DETECT_BACKUP="$(mktemp "${BUILD_ROOT}/detect.py.XXXXXX")"
cp -p "$DETECT_PY" "$DETECT_BACKUP"
if grep -qF "SUPPORT_LONGJMP='emscripten'" "$DETECT_PY"; then
    :
elif grep -qF "SUPPORT_LONGJMP='wasm'" "$DETECT_PY"; then
    sed "s/SUPPORT_LONGJMP='wasm'/SUPPORT_LONGJMP='emscripten'/g" "$DETECT_PY" > "${DETECT_BACKUP}.patched"
    cp "${DETECT_BACKUP}.patched" "$DETECT_PY"
    rm -f "${DETECT_BACKUP}.patched"
else
    echo "Godot source has an unknown SUPPORT_LONGJMP configuration" >&2
    exit 1
fi
if ! grep -qF "SUPPORT_LONGJMP='emscripten'" "$DETECT_PY"; then
    echo "Unable to enforce Emscripten longjmp mode" >&2
    exit 1
fi

TRACE_VALUE=0
if [ "$FLAVOR" = "trace" ]; then
    TRACE_VALUE=1
fi

SCONS_ARGS=(
    platform=web
    target=template_release
    arch=wasm32
    optimize=size
    wasm_simd=no
    threads=no
    dlink_enabled=no
    javascript_eval=yes
    module_webrtc_enabled=no
    module_webxr_enabled=no
    module_openxr_enabled=no
    module_mobile_vr_enabled=no
    module_camera_enabled=no
    module_enet_enabled=no
    module_upnp_enabled=no
)
if [ "$DISABLE_3D" = "true" ]; then
    SCONS_ARGS+=(disable_3d=yes)
fi
SCONS_ARGS+=("cppdefines=MINIGAME_STARTUP_TRACE=${TRACE_VALUE} MINIGAME_DEEP_TRACE=${TRACE_VALUE}")

rm -f "${REPO_ROOT}"/bin/godot.web.template_release.wasm32*.zip
(
    cd "$REPO_ROOT"
    scons -j"${MINIGAME_BUILD_JOBS:-$(nproc)}" "${SCONS_ARGS[@]}"
)
restore_detect

shopt -s nullglob
ARCHIVE_CANDIDATES=("${REPO_ROOT}"/bin/godot.web.template_release.wasm32*.zip)
shopt -u nullglob
if [ "${#ARCHIVE_CANDIDATES[@]}" -ne 1 ]; then
    echo "Expected exactly one packaged web template archive." >&2
    printf '  %s\n' "${ARCHIVE_CANDIDATES[@]:-<none>}" >&2
    exit 1
fi
TEMPLATE_ARCHIVE="${ARCHIVE_CANDIDATES[0]}"

for member in godot.js godot.wasm; do
    if ! unzip -l "$TEMPLATE_ARCHIVE" "$member" >/dev/null 2>&1; then
        echo "Packaged web template is missing ${member}: $TEMPLATE_ARCHIVE" >&2
        exit 1
    fi
done

PACKAGE_DIR="$(mktemp -d "${BUILD_ROOT}/template-package.XXXXXX")"
unzip -p "$TEMPLATE_ARCHIVE" godot.js > "${PACKAGE_DIR}/godot.js"
unzip -p "$TEMPLATE_ARCHIVE" godot.wasm > "${PACKAGE_DIR}/godot.wasm"
if [ ! -s "${PACKAGE_DIR}/godot.js" ] || [ ! -s "${PACKAGE_DIR}/godot.wasm" ]; then
    echo "Packaged web template contains empty engine files" >&2
    exit 1
fi

cp "${REPO_ROOT}/COPYRIGHT.txt" "${PACKAGE_DIR}/GODOT_COPYRIGHT.txt"
brotli --quality=11 --force --output="${PACKAGE_DIR}/godot.wasm.br" "${PACKAGE_DIR}/godot.wasm"
rm -f "${PACKAGE_DIR}/godot.wasm"
printf '%s\n' "$GODOT_VERSION" > "${PACKAGE_DIR}/version.txt"

sha256_file() {
    sha256sum "$1" | cut -d' ' -f1
}

JS_SHA="$(sha256_file "${PACKAGE_DIR}/godot.js")"
WASM_SHA="$(sha256_file "${PACKAGE_DIR}/godot.wasm.br")"

EDITOR_COMMITS_JSON="[]"
if [ "$SOURCE_COMMIT" != "$BASE_COMMIT" ]; then
    EDITOR_COMMITS_JSON="$(jq -cn --arg commit "$BASE_COMMIT" '[$commit]')"
fi

jq -n \
    --arg version "$GODOT_VERSION" \
    --arg commit "$SOURCE_COMMIT" \
    --arg emscripten "$EMSDK_VERSION" \
    --arg js_sha "$JS_SHA" \
    --arg wasm_sha "$WASM_SHA" \
    --arg template_id "$TEMPLATE_ID" \
    --arg flavor "$FLAVOR" \
    --arg tree_state "$SOURCE_TREE_STATE" \
    --arg base_tag "$GODOT_TAG" \
    --arg base_commit "$BASE_COMMIT" \
    --arg upstream_name "$UPSTREAM_NAME" \
    --arg upstream_version "$UPSTREAM_VERSION" \
    --arg upstream_commit "$UPSTREAM_COMMIT" \
    --arg scons_version "$SCONS_VERSION" \
    --argjson schema "$TEMPLATE_SCHEMA" \
    --argjson revision "$TEMPLATE_REVISION" \
    --argjson bridge_abi "$BRIDGE_ABI" \
    --argjson startup_abi "$STARTUP_ABI" \
    --argjson policy_schema "$POLICY_SCHEMA" \
    --argjson editor_commits "$EDITOR_COMMITS_JSON" \
    --argjson trace "$( [ "$FLAVOR" = "trace" ] && printf true || printf false )" \
    '{
      schema: $schema,
      godot: ({version: $version, commit: $commit}
        + (if ($editor_commits | length) > 0 then {editorCommits: $editor_commits} else {} end)),
      emscriptenVersion: $emscripten,
      profile: "2d_full",
      target: "release",
      revision: $revision,
      bridgeAbi: $bridge_abi,
      features: {simd: false, threads: false, wasmExceptions: false},
      artifacts: {
        "godot.js": {sha256: $js_sha},
        "godot.wasm.br": {sha256: $wasm_sha}
      },
      minigameStartup: {
        schema: 1,
        templateId: $template_id,
        flavor: $flavor,
        sourceCommit: $commit,
        sourceTreeState: $tree_state,
        baseTag: $base_tag,
        baseCommit: $base_commit,
        startupAbi: $startup_abi,
        policySchema: $policy_schema,
        disable3d: true,
        trace: {startup: $trace, deep: $trace},
        upstreamPlugin: {
          name: $upstream_name,
          version: $upstream_version,
          commit: $upstream_commit
        },
        toolchain: {sconsVersion: $scons_version}
      }
    }' > "${PACKAGE_DIR}/template.json"

find "$PACKAGE_DIR" -type f -exec chmod 0644 {} +
find "$PACKAGE_DIR" -type f -exec touch -t 198001010000 {} +

BUNDLE_NAME="${TEMPLATE_ID}_${GODOT_TAG}_emsdk-${EMSDK_VERSION}_2d-full_release_abi-${BRIDGE_ABI}_r${TEMPLATE_REVISION}_${FLAVOR}.zip"
BUNDLE_PATH="${OUTPUT_DIR}/${BUNDLE_NAME}"
rm -f "$BUNDLE_PATH" "${BUNDLE_PATH}.sha256" "${BUNDLE_PATH%.zip}.provenance.json"
(
    cd "$PACKAGE_DIR"
    zip -X -9 "$BUNDLE_PATH" godot.js godot.wasm.br version.txt template.json GODOT_COPYRIGHT.txt
)

(
    cd "$OUTPUT_DIR"
    sha256sum "$BUNDLE_NAME" > "${BUNDLE_NAME}.sha256"
)
BUNDLE_SHA="$(sha256_file "$BUNDLE_PATH")"
SCONS_ARGS_JSON="$(jq -cn '$ARGS.positional' --args "${SCONS_ARGS[@]}")"

jq -n \
    --arg template_id "$TEMPLATE_ID" \
    --arg flavor "$FLAVOR" \
    --arg source_commit "$SOURCE_COMMIT" \
    --arg tree_state "$SOURCE_TREE_STATE" \
    --arg base_tag "$GODOT_TAG" \
    --arg base_commit "$BASE_COMMIT" \
    --arg emscripten "$EMSDK_VERSION" \
    --arg scons_version "$SCONS_VERSION" \
    --arg upstream_name "$UPSTREAM_NAME" \
    --arg upstream_version "$UPSTREAM_VERSION" \
    --arg upstream_commit "$UPSTREAM_COMMIT" \
    --arg bundle_name "$BUNDLE_NAME" \
    --arg bundle_sha "$BUNDLE_SHA" \
    --arg js_sha "$JS_SHA" \
    --arg wasm_sha "$WASM_SHA" \
    --argjson bundle_abi "$BRIDGE_ABI" \
    --argjson startup_abi "$STARTUP_ABI" \
    --argjson policy_schema "$POLICY_SCHEMA" \
    --argjson scons_args "$SCONS_ARGS_JSON" \
    '{
      schema: 1,
      templateId: $template_id,
      flavor: $flavor,
      source: {
        repository: "https://github.com/hugebug4ever/godot",
        commit: $source_commit,
        treeState: $tree_state,
        baseTag: $base_tag,
        baseCommit: $base_commit
      },
      upstreamPlugin: {
        name: $upstream_name,
        version: $upstream_version,
        commit: $upstream_commit
      },
      toolchain: {
        emscriptenVersion: $emscripten,
        sconsVersion: $scons_version
      },
      build: {
        sconsArgs: $scons_args,
        bridgeAbi: $bundle_abi,
        startupAbi: $startup_abi,
        policySchema: $policy_schema
      },
      artifacts: {
        bundle: {file: $bundle_name, sha256: $bundle_sha},
        "godot.js": {sha256: $js_sha},
        "godot.wasm.br": {sha256: $wasm_sha}
      }
    }' > "${BUNDLE_PATH%.zip}.provenance.json"

"${SCRIPT_DIR}/verify_wasm_template.sh" "$BUNDLE_PATH" "${BUNDLE_PATH%.zip}.provenance.json"

echo "Validated template bundle: $BUNDLE_PATH"
echo "Flavor: $FLAVOR"
echo "Source commit: $SOURCE_COMMIT ($SOURCE_TREE_STATE)"
echo "Bundle SHA-256: $BUNDLE_SHA"
