#!/usr/bin/env python3
"""Turns a Verilog $readmemh text (Archie_MiSTer's rtl/riscdevide_rom.hex: comments, @addresses, one byte a word) into the 16,384-byte file roms/ide.rom.
Usage: hex2rom.py <in.hex> <out.rom>. The ROM is a third party's: for the person's own use, never commit it."""
import re, sys
t = open(sys.argv[1]).read()
t = re.sub(r"/\*.*?\*/|//[^\n]*", " ", t, flags=re.S)
rom, at = bytearray(b"\xff" * 16384), 0
seen = 0
for w in t.split():
    if w[0] == "@": at = int(w[1:], 16)
    else:
        if at >= len(rom) or len(w) > 2: sys.exit("hex2rom: not a 16 KB byte-wide file (address 0x%X, word %s)" % (at, w[:12]))
        rom[at] = int(w, 16); at += 1; seen += 1
if seen < 1024: sys.exit("hex2rom: only %d bytes in %s" % (seen, sys.argv[1]))
open(sys.argv[2], "wb").write(rom)
print("%s: %d bytes (%d from the file)" % (sys.argv[2], len(rom), seen))
