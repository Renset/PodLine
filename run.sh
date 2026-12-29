#!/bin/zsh
# Runs a measuring mode of a LAB build as PodLine.app (it has access to the microphone) and prints the result.
cd "${0:A:h}"; L=$(mktemp); open -n -W --stdout $L --stderr $L ${OUT:-build}/PodLine.app --args "$@"; cat $L; rm -f $L
