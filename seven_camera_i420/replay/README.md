# Follow a synthetic I420 frame into host memory

Open [the packet viewer](packet-viewer.html) directly in a browser with JavaScript and gzip `DecompressionStream` support. It works offline. Move the first slider to a record and the second to any eight-byte sample. Compare the offsets in the writer frame, Ethernet packet and host ring. All three offsets count from zero within their respective buffers.

This exercise isolates one 320 × 240 frame from the seven-camera lesson. A classroom XSim simulation read a synthetic image from local memory. A second simulation used those saved bytes to model Ethernet transport and writes to host memory. The three files under [evidence](evidence/) contain only simulated data. The replay checks one transfer. It cannot measure camera operation, link timing or seven-stream throughput.

## Run the checks

From the example root, use Python 3.8 or later with its standard library. No FPGA tools or network services are needed.

```sh
python3 replay/check.py
python3 replay/test_corruption.py
python3 -B replay/make-viewer.py --check
```

Expect `PCR1_PASS` with 115 valid frame check sequences, three `RECOVERY_PASS` lines and `FRAME_PASS bytes=115200`. The negative tests flip one bit at a time in temporary copies. Look for six `REJECT_PASS` lines covering the first Ethernet checksum, the host flag, the last padding byte and the first Y, U and V bytes. The last command checks that the single compressed snapshot inside the viewer matches the fixture files and prints `VIEWER_PASS`. Omit `--check` to refresh that snapshot.

To write the reconstructed image to a new file, run `python3 replay/check.py --save recovered.i420`. The file contains three consecutive planes with one byte per sample.

| Plane | Dimensions | Start byte | Bytes | CRC32 |
| --- | --- | ---: | ---: | --- |
| Y | 320 × 240 | 0 | 76,800 | `e15f4fec` |
| U | 160 × 120 | 76,800 | 19,200 | `ea4bc6eb` |
| V | 160 × 120 | 96,000 | 19,200 | `ce8504f3` |

## Decode one record

[The checker](check.py) reads the raw reference frame from `writer.i420.gz`. The wire dump `rgmii.hex.gz` contains one byte per line. Each packet spans 1,050 bytes including 8 preamble and delimiter bytes, a 14-byte Ethernet header, a 1,024-byte record and a 4-byte checksum. Each line of `host.hex.gz` prints one 256-bit word most significant byte first. Reverse each word to recover the order in host memory.

The first 16 bytes of a record hold the ASCII marker `PCR1`, frame ID 42 and image byte offset as two little-endian 32-bit integers, then payload length and flags as two little-endian 16-bit integers. Bit 0 marks the last record. The receiver sets bit 15 in the host copy. The checker reconstructs the frame using only the host payloads, compares each plane with the reference and checks the fixed CRCs.

Try record 76. Its payload starts at byte 76,608, leaving 192 Y bytes before U begins. Set the sample offset to 188 to straddle the boundary. Record 95 crosses from U to V. Record 114 carries the last 288 V bytes followed by 720 zero bytes.
