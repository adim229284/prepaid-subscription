#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
src="${root}/src/PrepaidSubscription.sol"
out="${root}/build"

if ! command -v solc >/dev/null 2>&1; then
  echo "solc not found on PATH" >&2
  exit 1
fi

if [ ! -f "${src}" ]; then
  echo "missing contract source: ${src}" >&2
  exit 1
fi

mkdir -p "${out}"
solc --version | head -n 2
solc --bin --abi --optimize "${src}" -o "${out}" --overwrite
echo "wrote ${out}/PrepaidSubscription.bin"
echo "wrote ${out}/PrepaidSubscription.abi"
