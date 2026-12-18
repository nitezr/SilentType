#!/bin/bash
# Development helper: compiles a locally exported lip model into the folder SilentType reads
# (~/Library/Application Support/SilentType/Models), the same place the in-app download uses.
#
#   scripts/install-lip-model.sh [DIR]
#
# DIR holds LipEncoder.mlpackage, LipDecoder.mlpackage and vocab.txt from tools/model/export_coreml.py
# (default: ./models).
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-models}"
DEST="${SILENTTYPE_HOME:-$HOME/Library/Application Support/SilentType}/Models"
for f in LipEncoder.mlpackage LipDecoder.mlpackage vocab.txt; do
    [ -e "$SRC/$f" ] || { echo "Missing $SRC/$f. Run tools/model/export_coreml.py first."; exit 1; }
done
mkdir -p "$DEST"
for m in LipEncoder LipDecoder; do
    rm -rf "$DEST/$m.mlmodelc"
    xcrun coremlcompiler compile "$SRC/$m.mlpackage" "$DEST" >/dev/null
done
cp "$SRC/vocab.txt" "$DEST/"
echo "Lip model installed in $DEST ($(du -sh "$DEST" | cut -f1))"
