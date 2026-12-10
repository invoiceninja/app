#!/bin/zsh
# Draws the menu bar ninja's parity references with the real Swift
# (docs/menu-bar-timer.md): compiles main.swift with the two files the Mac app
# draws and animates it with, and writes test/fixtures/ninja_parity. Needs a
# Mac; what it makes is committed, and ninja_parity_test.dart reads it.
set -e
here=${0:A:h}; root=$here/../..; tmp=$(mktemp -d)
trap 'rm -rf $tmp' EXIT
swiftc -O -o $tmp/parity $here/main.swift \
  $root/macos/Runner/NinjaMenuBarIcon.swift $root/macos/Runner/NinjaMenuBarMoves.swift
rm -rf $root/test/fixtures/ninja_parity
$tmp/parity $root/test/fixtures/ninja_parity \
  $root/macos/Runner/NinjaMenuBarIcon.swift $root/macos/Runner/NinjaMenuBarMoves.swift
