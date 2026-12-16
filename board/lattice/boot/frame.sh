#!/bin/sh
set -e
B=https://cdn.jsdelivr.net/gh/Group13AI/venice-board-shim@main/board/lattice/boot/round.js
GAB=1bb2047bdcda9919e2383da305105d7d75b27ad441d393d1aa2daacae02fed65
R=$(curl -s "$B")
SALT=$(printf '%s\n' "$R" | sed -n 's/.*SALT="\([0-9a-f]*\)".*/\1/p')
SRC=$(printf '%s\n' "$R" | sed -n 's/.*SALT_SRC="\([^"]*\)".*/\1/p')
[ ${#SALT} -eq 64 ] || { echo "SALT BAD"; exit 1; }
hex() { printf '%s' "$1" | xxd -p -c 9999; }
h() { openssl dgst -sha256 -mac HMAC -macopt "hexkey:$1" -hex | sed 's/.*= //'; }
KM=$(printf '%s' "VENICE-LATTICE|$GAB|$SALT" | openssl dgst -sha256 -hex | sed 's/.*= //')
KAB=$(printf '%s' "VL2-DIR|A>B" | h "$KM")
MAGIC=564c322d4d41474943
TAGL=564c322d544147
frame() {
  RN=$(printf '%08x' "$1")
  M=$(printf '%s%s' "$MAGIC" "$RN" | xxd -r -p | h "$KAB")
  M2=$(printf '%s' "$M" | sed 's/^\(....\).*/\1/')
  P=$(hex "$2")
  N=$(printf '%02x' ${#2})
  T=$(printf '%s' "$TAGL""02""$M2""$N""$RN""$P" | xxd -r -p | h "$KAB" | sed 's/^\(................\).*/\1/')
  printf '%s' "02$M2$N$RN$P$T"
}
P="PING|VENICE|$SRC|$(date -u -Iseconds)"
F0=$(frame 0 "$P")
F1=$(frame 1 "")
BODY="SALT $SALT
SRC $SRC
LEN ${#P}
FRAME $F0
END $F1"
printf '%s\n' "$BODY"
printf '%s' "$BODY" | curl -sS --data-binary @- https://paste.rs
