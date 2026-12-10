#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
: "${LUA:=lua}"
"$LUA" tests/main_test.lua
