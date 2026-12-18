#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright 2026 Carabiner Systems, Inc
# SPDX-License-Identifier: Apache-2.0
#
# generate.sh — generates one SBOM of the whole repository using
# `unpack extract --unified`, or one for each codebase using
# `unpack extract --multi`.

set -euo pipefail

# ---------------------------------------------------------------------------
# Resolve inputs
# ---------------------------------------------------------------------------
FORMAT="${INPUT_FORMAT:-spdx}"
FILES_FLAG="${INPUT_FILES:-false}"
ATTEST_FLAG="${INPUT_ATTEST:-false}"
SIGN_FLAG="${INPUT_SIGN:-false}"
NETWORKING="${INPUT_NETWORKING:-}"
UNIFIED_FLAG="${INPUT_UNIFIED:-true}"

case "${UNIFIED_FLAG}" in
  true|false) ;;
  *)
    echo "::error::unified must be 'true' or 'false'; got: ${UNIFIED_FLAG}"
    exit 1
    ;;
esac

# Signing uses the job's workload identity, which is only available when the
# workflow grants id-token: write. Fail early with a useful message.
if [[ "${SIGN_FLAG}" == "true" && -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]]; then
  echo "::error::Signing requires the job to grant the 'id-token: write' permission."
  exit 1
fi

if [[ -n "${INPUT_OUTPUT_PATH:-}" ]]; then
  OUTPUT_PATH="${INPUT_OUTPUT_PATH}"
else
  OUTPUT_PATH="$(mktemp -d)"
fi

# `spdx` stays on SPDX 2.3 for callers that already have it in a script;
# `spdx3` is a name of its own, matching how unpack selects the versions.
# The extension is the format's whether the file holds a bare SBOM or, with
# --attest or --sign, an in-toto statement or a sigstore bundle wrapping it.
case "${FORMAT}" in
  spdx)            EXTRACT_FMT="spdx"      ; EXT="spdx.json"  ;;
  spdx3)           EXTRACT_FMT="spdx3"     ; EXT="spdx3.json" ;;
  cyclonedx|cdx)   EXTRACT_FMT="cyclonedx" ; EXT="cdx.json"   ;;
  *)
    echo "::error::Unsupported format '${FORMAT}'. Use 'spdx', 'spdx3' or 'cyclonedx'."
    exit 1
    ;;
esac

# Derive the output prefix from the GitHub org and repo name.
OWNER="${GITHUB_REPOSITORY%%/*}"
REPO="${GITHUB_REPOSITORY##*/}"
PREFIX="${OWNER}-${REPO}-"

mkdir -p "${OUTPUT_PATH}"

# ---------------------------------------------------------------------------
# Build common flags
# ---------------------------------------------------------------------------
# One SBOM of the repository with all of its codebases, or one for each
# codebase. The unified one is asked of the unpack that is installed: a
# release that has no --unified yet fails here.
MODE="--unified"
if [[ "${UNIFIED_FLAG}" == "false" ]]; then
  MODE="--multi"
fi
EXTRACT_ARGS=("${MODE}" -f "${EXTRACT_FMT}" -o "${OUTPUT_PATH}" --output-prefix "${PREFIX}")

if [[ "${FILES_FLAG}" == "true" ]]; then
  EXTRACT_ARGS+=(--files)
fi

# --sign implies --attest in unpack, but pass both when asked to keep the
# invocation explicit in the logs.
if [[ "${ATTEST_FLAG}" == "true" ]]; then
  EXTRACT_ARGS+=(--attest)
fi

if [[ "${SIGN_FLAG}" == "true" ]]; then
  EXTRACT_ARGS+=(--sign)
fi

# Leave the flag out when unset so unpack's own default applies.
if [[ -n "${NETWORKING}" ]]; then
  EXTRACT_ARGS+=(--networking "${NETWORKING}")
fi

# Ignore patterns
if [[ -n "${INPUT_IGNORE:-}" ]]; then
  while IFS= read -r pattern; do
    pattern="$(echo "${pattern}" | xargs)"
    [[ -z "${pattern}" ]] && continue
    EXTRACT_ARGS+=("--ignore" "${pattern}")
  done <<< "${INPUT_IGNORE}"
fi

# External references, one for each line. A reference is passed whole: its
# URL can have commas and spaces are not part of it.
if [[ -n "${INPUT_EXT_REF:-}" ]]; then
  while IFS= read -r ref; do
    ref="$(echo "${ref}" | xargs)"
    [[ -z "${ref}" ]] && continue
    EXTRACT_ARGS+=("--ext-ref" "${ref}")
  done <<< "${INPUT_EXT_REF}"
fi

# ---------------------------------------------------------------------------
# Which codebases to extract: the ones named, the ones of the ecosystems
# named, or all of them when neither is given.
# ---------------------------------------------------------------------------
SELECT=false
CODEBASES=()
if [[ -n "${INPUT_CODEBASES:-}" ]]; then
  # User specified explicit codebase IDs.
  SELECT=true
  while IFS= read -r cb; do
    cb="$(echo "${cb}" | xargs)"
    [[ -z "${cb}" ]] && continue
    CODEBASES+=("${cb}")
  done <<< "${INPUT_CODEBASES}"
elif [[ -n "${INPUT_ECOSYSTEMS:-}" ]]; then
  # Filter by ecosystems: discover codebases, keep only matching ones.
  SELECT=true
  LS_JSON="$(unpack ls --format json)"
  while IFS= read -r id; do
    lang="${id%%:*}"
    while IFS= read -r eco; do
      eco="$(echo "${eco}" | xargs)"
      [[ -z "${eco}" ]] && continue
      if [[ "${lang}" == "${eco}" ]]; then
        CODEBASES+=("${id}")
        break
      fi
    done <<< "${INPUT_ECOSYSTEMS}"
  done < <(echo "${LS_JSON}" | jq -r '.codebases[].id')
fi

# ---------------------------------------------------------------------------
# Extract, in one run of unpack: it takes every codebase selected, for the
# one SBOM of the repository as for one SBOM each.
# ---------------------------------------------------------------------------
if [[ "${SELECT}" == "false" ]]; then
  # Extract all codebases at once.
  echo "::group::Extracting all codebases"
  unpack extract "${EXTRACT_ARGS[@]}"
  echo "::endgroup::"
elif [[ ${#CODEBASES[@]} -eq 0 ]]; then
  # A selection that matches nothing extracts nothing: it is not all of them.
  :
else
  SELECTED=()
  for cb in "${CODEBASES[@]}"; do
    SELECTED+=(-c "${cb}")
  done
  echo "::group::Extracting ${CODEBASES[*]}"
  unpack extract "${EXTRACT_ARGS[@]}" "${SELECTED[@]}"
  echo "::endgroup::"
fi

# ---------------------------------------------------------------------------
# Settle the extension unpack actually used.
#
# Unlike sbom/image, this action does not name the files: it passes a
# directory and unpack derives each name from the codebase id. Releases whose
# codebaseOutputFilename has no SPDX 3 case fall through to a bare ".json" for
# spdx3, so look for what is on disk rather than assuming, and keep working
# either way.
# ---------------------------------------------------------------------------
if [[ "${FORMAT}" == "spdx3" ]] && \
   ! compgen -G "${OUTPUT_PATH}/${PREFIX}*.spdx3.json" > /dev/null; then
  EXT="json"
fi

# ---------------------------------------------------------------------------
# Rename files to apply the naming convention for top-level codebases.
#
# unpack writes files as: PREFIX + sanitized-id + .ext
# For top-level codebases (ecosystem:.) unpack produces e.g. "prefix-golang.spdx.json"
# which is already correct when there are multiple top-level codebases.
#
# When there is only ONE top-level codebase, the convention drops the ecosystem
# entirely: "org-repo.spdx.json" instead of "org-repo-golang.spdx.json".
#
# The unified SBOM is written as "prefix-unified.spdx.json", which reads here
# as a single top-level file: it becomes "org-repo.spdx.json" too, the SBOM
# of the repository.
# ---------------------------------------------------------------------------
TOP_FILES=()
for f in "${OUTPUT_PATH}/${PREFIX}"*".${EXT}"; do
  [[ ! -f "${f}" ]] && continue
  basename="$(basename "${f}")"
  # Check if this looks like a top-level codebase file (prefix + ecosystem + ext only)
  stripped="${basename#"${PREFIX}"}"
  stripped="${stripped%."${EXT}"}"
  # A top-level codebase has no dashes in the stripped part (just the ecosystem name)
  if [[ "${stripped}" != *-* && -n "${stripped}" ]]; then
    TOP_FILES+=("${f}")
  fi
done

if [[ ${#TOP_FILES[@]} -eq 1 ]]; then
  # Single top-level codebase: rename to drop the ecosystem
  DEST="${OUTPUT_PATH}/${OWNER}-${REPO}.${EXT}"
  mv "${TOP_FILES[0]}" "${DEST}"
fi

# ---------------------------------------------------------------------------
# Collect generated files and set output
# ---------------------------------------------------------------------------
GENERATED_FILES=()
for f in "${OUTPUT_PATH}/${PREFIX}"*".${EXT}" "${OUTPUT_PATH}/${OWNER}-${REPO}.${EXT}"; do
  [[ -f "${f}" ]] && GENERATED_FILES+=("${f}")
done

if [[ ${#GENERATED_FILES[@]} -eq 0 ]]; then
  echo "::warning::No SBOMs were generated."
  echo "files=" >> "${GITHUB_OUTPUT}"
  exit 0
fi

{
  echo "files<<EOF"
  printf '%s\n' "${GENERATED_FILES[@]}"
  echo "EOF"
} >> "${GITHUB_OUTPUT}"

echo "Successfully generated ${#GENERATED_FILES[@]} SBOM(s)."
