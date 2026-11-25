#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHADER_DIR="${ROOT_DIR}/shaders"
OUT_DIR="${SHADER_DIR}/generated"

mkdir -p "${OUT_DIR}/wgsl" "${OUT_DIR}/spirv"

for cmd in slangc naga spirv-val; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "ERROR: Required shader tool '${cmd}' not found in PATH" >&2
        exit 1
    fi
done

mapfile -t SLANG_FILES < <(find "${SHADER_DIR}" -type f -name '*.slang' | sort)
if [[ ${#SLANG_FILES[@]} -eq 0 ]]; then
    echo "ERROR: No .slang files found under ${SHADER_DIR}" >&2
    exit 1
fi

echo "Checking ${#SLANG_FILES[@]} Slang shader(s)..."
for src in "${SLANG_FILES[@]}"; do
    rel="${src#${SHADER_DIR}/}"
    stem="${rel%.slang}"
    flat="${stem//\//__}"
    wgsl_out="${OUT_DIR}/wgsl/${flat}.wgsl"
    spv_out="${OUT_DIR}/spirv/${flat}.spv"

    echo "  [slangc -> wgsl]  ${rel}"
    slangc "${src}" -I "${SHADER_DIR}/common" -I "${SHADER_DIR}" -warnings-as-errors all -target wgsl -o "${wgsl_out}"

    echo "  [naga validate]   ${wgsl_out#${ROOT_DIR}/}"
    naga "${wgsl_out}"

    echo "  [slangc -> spirv] ${rel}"
    slangc "${src}" -I "${SHADER_DIR}/common" -I "${SHADER_DIR}" -warnings-as-errors all -target spirv -o "${spv_out}"

    echo "  [spirv-val]       ${spv_out#${ROOT_DIR}/}"
    spirv-val --target-env vulkan1.2 "${spv_out}"
done

echo "All ${#SLANG_FILES[@]} Slang shaders compiled and validated cleanly for WGSL and SPIR-V."
