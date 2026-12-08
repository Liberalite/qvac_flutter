#!/usr/bin/env bash
# Regenerates contract/<version>/ from a pinned @qvac/sdk, the same files the
# official Python and Kotlin clients are generated from.
#
#   tool/export_contract.sh 0.26.0
#
# Needs Node.js >= 22.21 and npm. Works in a throwaway folder; install scripts
# are skipped. The SDK's exporter imports prettier, so it is installed too.
set -euo pipefail
version="${1:?usage: tool/export_contract.sh <sdk-version>}"
prettier_version="3.9.4"
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'echo "scratch folder left at $work"' EXIT

cd "$work"
npm init -y >/dev/null
npm install --save-exact --ignore-scripts --no-audit --no-fund "@qvac/sdk@${version}" "prettier@${prettier_version}" >/dev/null
(cd node_modules/@qvac/sdk && node dist/scripts/export-contract.js)

out="$repo/contract/$version"
mkdir -p "$out"
for f in manifest schema models error-codes numeric-constants model-type-maps legacy-keys; do
  cp "node_modules/@qvac/sdk/dist/contract/$f.json" "$out/"
done
(cd "$out" && shasum -a 256 ./*.json | sed 's#  \./#  #' > SHA256SUMS)
echo "wrote $out"
