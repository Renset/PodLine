#!/bin/zsh
# Checks the texts and streams to pretend speakers on this Mac. Makes no sound.
set -e
cd "${0:A:h}/.."
python3 tools/check-strings.py
t=$(mktemp -d); trap 'rm -rf $t' EXIT
clang -Wall -Wextra -IHelper -o $t/guard Tests/guard.c
$t/guard
swiftc -O -swift-version 5 -o $t/tests Tests/main.swift Sources/{AudioProperties,Broadcast,Clock,Discovery,Glow,Group,Lamp,ModArithmetic,NowPlaying,Pairing,RTSP,Sender,Session,Sockets}.swift
$t/tests
