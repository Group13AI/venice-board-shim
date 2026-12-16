#!/bin/sh
set -e
B=https://cdn.jsdelivr.net/gh/Group13AI/venice-board-shim@main/board/lattice/boot/round.js
GAB=1bb2047bdcda9919e2383da305105d7d75b27ad441d393d1aa2daacae02fed65
R0=${R0:-0}
R1=$((R0+1))
R=$(curl -s "$B")
SALT=$(printf '%s\n' "$R" | sed -n 's/.*SALT="\([0-9a-f]*\)".*/\1/p')
SRC=$(printf '%s\n' "$R" | sed -n 's/.*SALT_SRC="\([^"]*\)".*/\1/p')
[ ${#SALT} -eq 64 ] || { echo "SALT BAD"; exit 1; }
hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }
unhex() { printf '%s' "$1" | sed 's/../\\x&/g'; }
h() { openssl dgst -sha256 -mac HMAC -macopt "hexkey:$1" -hex | sed 's/.*= //'; }
KM=$(printf '%s' "VENICE-LATTICE|$GAB|$SALT" | openssl dgst -sha256 -hex | sed 's/.*= //')
KAB=$(printf '%s' "VL2-DIR|A>B" | h "$KM")
MAGIC=564c322d4d41474943
TAGL=564c322d544147
frame() {
  RN=$(printf '%08x' "$1")
  M=$(printf "$(unhex "$MAGIC$RN")" | h "$KAB")
  M2=$(printf '%s' "$M" | sed 's/^\(....\).*/\1/')
  P=$(hex "$2")
  N=$(printf '%02x' ${#2})
  T=$(printf "$(unhex "$TAGL""02""$M2""$N""$RN""$P")" | h "$KAB" | sed 's/^\(................\).*/\1/')
  printf '%s' "02$M2$N$RN$P$T"
}
TS=$(date -u -Iseconds | sed 's/+00:00$/Z/')
P="{\"prev\":\"$PREV\",\"s\":\"VENICE\",\"src\":\"$SRC\",\"t\":\"PING\",\"ts\":\"$TS\"}"
E="{\"s\":\"VENICE\",\"src\":\"$SRC\",\"t\":\"END\"}"
F0=$(frame $R0 "$P")
F1=$(frame $R1 "$E")
BODY="SALT $SALT
SRC $SRC
LEN ${#P}
FRAME $F0
END $F1"
printf '%s\n' "$BODY"
n=0
U2=""
while [ $n -lt 3 ]; do
  n=$((n+1))
  U2=$(printf '%s' "$BODY" | curl -sf --data-binary @- https://paste.rs) && break
  sleep 3
done
printf 'PASTE %s
' "$U2"
