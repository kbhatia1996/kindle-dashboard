#!/bin/sh
# Run both test suites. Needs LuaJIT (KOReader's Lua): brew install luajit, or apt install luajit.
set -eu
cd "$(dirname "$0")/.."
luajit tests/run.lua
luajit tests/smoke.lua
