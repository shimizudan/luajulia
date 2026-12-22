#!/bin/sh
# Build the CTAN upload archive dist/juliatex.zip
#   dist/juliatex.zip
#   ├── juliatex/            (sources, documentation, README)
#   └── juliatex.tds.zip     (TDS tree for installation in TeX distributions)
set -eu
cd "$(dirname "$0")"

PKG=juliatex
CODE="juliatex.sty juliatex.lua juliatex-server.jl"
DOCS="README.md LICENSE juliatex-doc.tex juliatex-doc.pdf example.tex example.pdf latexmkrc"

# documentation is built from a clean cache so that all code really runs
rm -rf juliatex-cache
lualatex -shell-escape -interaction=nonstopmode juliatex-doc.tex >/dev/null
lualatex -shell-escape -interaction=nonstopmode juliatex-doc.tex >/dev/null
lualatex -shell-escape -interaction=nonstopmode example.tex >/dev/null
if grep -q '^!' juliatex-doc.log example.log; then
  echo "LaTeX errors; see the .log files" >&2; exit 1
fi

rm -rf dist && mkdir -p dist/stage/$PKG dist/tds/tex/lualatex/$PKG dist/tds/doc/lualatex/$PKG
cp $CODE $DOCS dist/stage/$PKG/
cp $CODE dist/tds/tex/lualatex/$PKG/
cp $DOCS dist/tds/doc/lualatex/$PKG/
chmod 644 dist/stage/$PKG/* dist/tds/tex/lualatex/$PKG/* dist/tds/doc/lualatex/$PKG/*

export COPYFILE_DISABLE=1   # no macOS ._ files
(cd dist/tds && zip -q -r -X ../stage/$PKG.tds.zip tex doc)
(cd dist/stage && zip -q -r -X ../$PKG.zip $PKG $PKG.tds.zip)
rm -rf dist/tds

echo "built dist/$PKG.zip"
unzip -l dist/$PKG.zip
