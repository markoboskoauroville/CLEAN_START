#!/bin/sh
# Leftover background items: compiles the one module with its tests and runs them on planted plists in a temporary folder.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -swift-version 5 -parse-as-library -o "$T/t" app/Leftovers.swift tests/LeftoversTests.swift
"$T/t"
