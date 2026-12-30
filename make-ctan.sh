#!/bin/sh
# Build the CTAN upload archive dist/luajulia.zip
#   dist/luajulia.zip
#   └── luajulia/            (sources, documentation, README)
# No TDS archive: CTAN does not need one unless a distribution asks for it.
set -eu
cd "$(dirname "$0")"

PKG=luajulia
CODE="luajulia.sty luajulia.lua luajulia-server.jl"
DOCS="README.md LICENSE luajulia-doc.tex luajulia-doc.pdf luajulia-example.tex luajulia-example.pdf"

# documentation is built from a clean cache so that all code really runs
rm -rf luajulia-cache
lualatex -shell-escape -interaction=nonstopmode luajulia-doc.tex >/dev/null
lualatex -shell-escape -interaction=nonstopmode luajulia-doc.tex >/dev/null
lualatex -shell-escape -interaction=nonstopmode luajulia-example.tex >/dev/null
if grep -q '^!' luajulia-doc.log luajulia-example.log; then
  echo "LaTeX errors; see the .log files" >&2; exit 1
fi

rm -rf dist && mkdir -p dist/stage/$PKG
cp $CODE $DOCS dist/stage/$PKG/
chmod 644 dist/stage/$PKG/*

export COPYFILE_DISABLE=1   # no macOS ._ files
(cd dist/stage && zip -q -r -X ../$PKG.zip $PKG)

echo "built dist/$PKG.zip"
unzip -l dist/$PKG.zip
