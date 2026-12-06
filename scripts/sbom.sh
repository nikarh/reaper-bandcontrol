#!/usr/bin/env bash
# Writes the SPDX SBOM of a binary built with cargo-auditable (the extension library or the app), from the dependency
# list embedded in it, and fails when the list is missing: the SBOM must name the crate the binary was built from.
# Syft reads ELF, PE and Mach-O, universal ones included. Run it through mise, which provides Syft.
#
#   scripts/sbom.sh FILE CRATE [SBOM, default FILE.spdx.json]
set -euo pipefail
file=${1:?usage: sbom.sh FILE CRATE [SBOM]}
crate=${2:?usage: sbom.sh FILE CRATE [SBOM]}
sbom=${3:-${file}.spdx.json}

SYFT_CHECK_FOR_APP_UPDATE=false syft scan -q "file:${file}" -o "spdx-json=${sbom}"
crates='[.packages[] | select(.SPDXID | startswith("SPDXRef-Package-rust-crate-"))]'
jq -e --arg crate "${crate}" "${crates} | any(.name == \$crate)" "${sbom}" > /dev/null \
  || { echo "${file}: ${sbom} doesn't list the ${crate} crate (built without cargo-auditable?)" >&2 && exit 1; }
echo "${sbom}: $(jq "${crates} | length" "${sbom}") crates"
