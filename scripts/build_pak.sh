#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LSLIB_DIR="${LSLIB_DIR:-/home/antigravity/.tools/lslib/Packed/Tools}"
MOD_NAME="GloomStalker5e"
MOD_UUID="cd76f359-6381-439b-9edc-addf3efae182"
VERSION64="72057596185411584"
STAGING_DIR="${ROOT_DIR}/build/staging"
DIST_DIR="${ROOT_DIR}/dist"

if [[ ! -f "${LSLIB_DIR}/LSLib.dll" ]]; then
    echo "Error: LSLib.dll not found in ${LSLIB_DIR}" >&2
    echo "Set LSLIB_DIR=/path/to/Packed/Tools (from Norbyte/lslib ExportTool)." >&2
    exit 1
fi

# Run static validation before building
python3 "${ROOT_DIR}/scripts/validate_mod.py"

# Check Lua syntax and run unit tests if lua/luac are available
if command -v luac >/dev/null 2>&1; then
    while IFS= read -r -d '' lua_file; do
        luac -p "${lua_file}"
        echo "[OK]   Lua syntax valid: ${lua_file#${ROOT_DIR}/}"
    done < <(find "${ROOT_DIR}/Mod" -type f -name '*.lua' -print0)
fi
if command -v lua5.4 >/dev/null 2>&1; then
    lua5.4 "${ROOT_DIR}/tests/test_gloom_stalker_5e.lua"
fi

rm -rf "${STAGING_DIR}" "${DIST_DIR}"
mkdir -p "${STAGING_DIR}" "${DIST_DIR}"

# Build cross-platform LSLib PakBuilder helper
echo "Building PakBuilder..."
dotnet build "${ROOT_DIR}/tools/PakBuilder/PakBuilder.csproj" -c Release -p:LSLibDir="${LSLIB_DIR}" --nologo -v quiet
PAK_BUILDER="${ROOT_DIR}/tools/PakBuilder/bin/Release/net8.0/PakBuilder.dll"

# Copy mod source tree into staging
cp -R "${ROOT_DIR}/Mod/." "${STAGING_DIR}/"

# Compile all .loca.xml files into binary .loca files and remove XML sources from staging
while IFS= read -r -d '' xml_file; do
    loca_file="${xml_file%.xml}"
    dotnet "${PAK_BUILDER}" convert-loca "${xml_file}" "${loca_file}"
    rm -f "${xml_file}"
done < <(find "${STAGING_DIR}/Localization" -type f -name '*.loca.xml' -print0)

# Pack into LSPK v18 .pak
PAK_PATH="${DIST_DIR}/${MOD_NAME}.pak"
dotnet "${PAK_BUILDER}" create-package "${STAGING_DIR}" "${PAK_PATH}"

# Compute MD5 and generate BG3 Mod Manager info.json
MD5_HASH="$(md5sum "${PAK_PATH}" | awk '{print $1}')"
cat > "${DIST_DIR}/info.json" <<EOF
{
  "Mods": [
    {
      "Author": "Poromoks",
      "Name": "Gloom Stalker 5e",
      "Folder": "${MOD_NAME}",
      "Version": "${VERSION64}",
      "Description": "BG3SE-powered mod updating Gloom Stalker Ranger's Dread Ambusher and Umbral Sight to canonical D&D 5e rules.",
      "UUID": "${MOD_UUID}",
      "Created": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
      "Dependencies": [],
      "Group": "f05248b3-72d2-4d30-a341-72b3056384b8"
    }
  ],
  "MD5": "${MD5_HASH}"
}
EOF

# Create BG3MM-ready ZIP archive
ZIP_PATH="${DIST_DIR}/${MOD_NAME}.zip"
(cd "${DIST_DIR}" && zip -q "${ZIP_PATH}" "${MOD_NAME}.pak" "info.json")

echo ""
echo "Verifying package contents..."
dotnet "${PAK_BUILDER}" list-package "${PAK_PATH}"

echo ""
echo "Build complete:"
echo "  PAK: ${PAK_PATH} (MD5: ${MD5_HASH})"
echo "  ZIP: ${ZIP_PATH}"
