## Cold contact convention (DN-008)

A cold receiver who has never spoken to us can recover the message:
- Discovery: certificate transparency logs for x1.7thirteen.org.
- Hello: board/hello.js exists (one byte). Its presence is the ring.
- Seed: seed = sha256_hex("DN008|" + "7thirteen.org")
- Candidate names: name(n) = first 16 hex chars of sha256_hex(seed + "|" + decimal n), for n = 0..119. Files at board/cold/<name>.js; existence = bit 1, absence = bit 0, MSB-first.
- Frame: [0xE1][len][payload][CRC32:4]. CRC-32/IEEE, init 0xFFFFFFFF, reflected, xorout 0xFFFFFFFF, over magic+len+payload, stored big-endian.
- General convention for future hosts: seed = sha256_hex("COLD|" + host), same naming/frame.
