# Acorn Archimedes core for TRX64U-MultiCore

The Acorn Archimedes, the first home computer with an ARM processor, for the [TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) host on the Commodore 64 Ultimate: 26-bit ARM
(Amber a23), MEMC, VIDC, IOC, 4 MB RAM, two floppy drives and two hard disks. The machine is [Archie_MiSTer](https://github.com/MiSTer-devel/Archie_MiSTer), the Archie core by Stephen Leary.
It is a **large core**: host and core are one bitstream; power-cycle the C64 Ultimate to return to the menu. Credits: [CREDITS.md](CREDITS.md).

**Status: experimental, core id `acorn26`, release v0.4.0 for host 0.4.0. RISC OS 3.10 and 3.11 run on the C64 Ultimate with picture (also mode 23, 1152 x 896), stereo sound, mouse, floppies (also formatting them) and hard disk.** v0.4.0 is the same machine with a new menu app; it runs on a C64 Ultimate (XC7A50T, 2026-12-30). The new file for the XC7A100T runs on real hardware too (2026-12-31), the same as the other one.

## What you need (nothing is included)
No ROM, disk image or firmware is in this repository or in the `.cor`. From your own machine:

| File on the stick | What | Needed? |
|---|---|---|
| `/cores/acorn26/roms/riscos.rom` | RISC OS 3.10 or 3.11, one file of 2,097,152 bytes | yes; without it you see a test picture and a message that names the file |
| `/cores/acorn26/roms/ide.rom` | the ROM of the IDE card, 16,384 bytes | only for hard disks |

RISC OS 2.00, 2.01 and Arthur do not start yet. Another `.rom` can be started from the file browser ("Load as RISC OS ROM") or chosen in the setting "RISC OS ROM"; the core remembers it.
If your `ide.rom` is a text file of hex numbers (`$readmemh` format), `cores/acorn26/tools/hex2rom.py <text file> ide.rom` makes the binary file.

## Install
Download the file for your FPGA: `acorn26.cor` for the XC7A50T (C64 Ultimate), `acorn26_100T.cor` for the XC7A100T; the host refuses the other one. Copy it to `/cores` on the stick as `acorn26.cor`, and put the ROMs in the folder above. Built for host 0.4.0.

## Use
Use a USB mouse: left = Select, middle = Menu, right = Adjust. The C64 keyboard types what is printed on its keys; C= gives the keys it has not got:

| C64 keys | Archimedes |
|---|---|
| C= + F7 | F12 (the command line) |
| C= + F1 / F3 / F5 | F9 / F10 / F11 |
| RUN/STOP | Escape |
| C= + `.` | `_` |
| C= + `/` | backslash |
| C= + CTRL | Alt |
| C= + DEL / HOME | Delete / Copy |
| C= + RESTORE | the core's menu |

**Floppies** (`.adf`, 800 KB, ADFS D and E): "Create blank floppy", then "Mount FD0" or "Mount FD1"; in RISC OS they are `:0` and `:1`. RISC OS can format them as 800K E or D.
**Hard disks** (`.hdf`): "Create blank hard disk" (20, 100 or 500 MB), "Mount HD0" or "Mount HD1", then Reset. What you write is saved to the image on the stick; wait a few seconds before you switch off.
**Settings:** *Video system* NTSC 60 Hz (default) or PAL 50 Hz, for HDMI and the A/V port. The CMOS RAM is saved per ROM; "Reset CMOS RAM to defaults" clears it.

**Mode 23** (1152 x 896, black and white) is shown dot for dot. On the command line (C= + F7) type these two lines, RETURN after each, then press RETURN on an empty line and use the core's Reset:
```
configure monitortype 2
configure wimpmode 23
```
Set the HDMI picture to **Integer** for it: *Fit* and *Fill* enlarge it by a fraction, which puts a plaid pattern over RISC OS's dotted grey. "Reset CMOS RAM to defaults" brings the colour desktop back.

**A program that comes as an `.adf` with one file in it that RISC OS will not run** ("No run action specified for this file type") is usually a RISC OS zip archive.
`python3 cores/acorn26/tools/zip2adf.py <the .adf or .zip> <name>` on your PC unpacks it to ordinary floppy images `<name>1.adf`, `<name>2.adf` ...

## Known limits
- RISC OS before 3.10 does not start.
- Floppies hold 800 KB only: formats of another layout (640K L, DOS 720K) end in "Disc error 10" and leave the image as it was.
- Screen modes over 640 x 512 other than mode 23 are shown at half size.
- Mode 23: each line is refreshed about 34 times a second; on the A/V port the 896 lines are squeezed into a TV picture, so small text is hard to read there.
- Tested so far: a 20 MB hard disk as HD0, the C64 keyboard and a USB mouse. HD1, the larger hard disks and a USB keyboard should work but have had little or no testing.

Please report problems as GitHub issues.

## Build
See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). This repository is an overlay for a TRX64U-MultiCore v0.4.0 checkout, not a checkout itself.

## Licence
GPL v3: see [LICENSE](LICENSE). The machine's files keep their own terms (GPL v3 or later, LGPL 2.1, BSD): [PROVENANCE.md](PROVENANCE.md).
