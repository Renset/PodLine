#!/bin/zsh
# Renders one speaker at a time on the processor (GPU=1 for the graphics chip). Stops by itself when the Mac runs low on memory.
# Usage: tools/render.sh <mini|homepod|homeview> <on|off|shadow|light|light0|light1|light2|glass> <file.png> [size] [samples] [color]
cd "${0:A:h}/.."
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
free() { memory_pressure -Q | awk '/free percentage/{print $NF+0}' }
(( $(free) >= 25 )) || { echo "only $(free)% of memory is free, not rendering"; exit 1 }
pgrep -xq Blender && { echo "Blender is already running, not rendering"; exit 1 }
nice -n 15 $blender -b --factory-startup -P tools/speakers.py -- "$@" & job=$!
low=100
while kill -0 $job 2>/dev/null; do
  now=$(free); (( now < low )) && low=$now
  (( now < 10 )) && { kill -9 $job; echo "stopped: only $now% of memory was left"; exit 1 }
  sleep 0.3
done
wait $job; code=$?; echo "lowest free memory: $low%"; exit $code
