# Arxan: the start crash C1 (and C5)

`0xC0000096` at `0x14031FF13` (C1), a fault at `0x1401C7CB5` (C5), a few percent of the starts, at PLAY ONLINE.

## Cause (proven 18 Dec 2026)

Eight game functions are stored encrypted as **one group** (about 15.6 KB): `0x1401C7C80` (C5), `0x1401EB340`,
`0x1402FB8A0`, `0x14031FE60` (C1), `0x1404204D0`, `0x140420F50`, `0x140433CB0`, `0x140519AF0`. On entry each one
decrypts the whole group from its **own source table** (8 blocks of 0x3D80 bytes); on exit the group is scrambled again.

The repair guard `0x151692BAB` fills all eight source tables from a master copy at `0x1514C8893` (64 blocks). It only
writes their **raw form** (`master XOR 0xC2EC5BBE`), not the form the functions need. Normal starts never run it after
the unpack. When it does run, the next call of one of the eight functions decrypts garbage and crashes. Why Arxan
starts the repair in some starts is not known; a slow start seems to make it more likely.

Proof:
- The bytes in every C1 dump (`83C1DAB0 7CBE55C7 ...` at `0x14031FE98`) fit master block 21, which is table 5 of
  `0x14031FE60`, with the key `0xC2EC5BBE`. The key was computed from the dump first and then found in the guard.
- Writing the raw form into the tables of a healthy client gives the same crash, address and bytes.
- With the write blocked, a start in which the guard did run went on to the lobby.
- Calling the real guard in a healthy client at the menu: with the fix 0 of 8 tables change and the lobby opens; with
  `-no-table-guard` all 8 are raw and PLAY ONLINE crashes at `0x14031FF13` with the same bytes.

Not the cause: one thread scrambling the group while another runs it. Keeping the group decrypted did not help
(5 crashes in 32 starts with it, 1 in 33 without; branch `arxan-decrypt`).

## Fix

`table_guard` in `src/client/component/arxan/arxan.cpp`: at unpack it checks the eight tables against known hashes,
then the healer hook skips every write into them. `-no-table-guard` switches it off. load_times.log:

- `table_guard: source tables valid, protected` in every start
- `table_guard: repair write to 0x... BLOCKED`: the guard ran; before the fix this start would have crashed
- `NOT protected`: the tables were not valid at unpack; then the fix does nothing

## Tools

- `tools/arxan/guard-emu.py <function> <body>`: runs a guard in an emulator over the decrypted module dump.
- `tools/arxan/start-ab.py`: cold-start A/B with and without `-no-table-guard`.
