#!/bin/bash
# textenc.goose の試験。Goose が入った環境で: bash test/run-test.sh
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cp "$HERE/textenc.goose" "$HERE/cp932.tbl" "$HERE/test/enc_test.goose" "$W/"
cd "$W"
goose build enc_test.goose -o enc_test
./enc_test
