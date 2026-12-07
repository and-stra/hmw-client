# Memory on a 16 GB PC (N24, 4 Dec 2026)

The client commits a lot of memory, most of it the display driver's (not a leak - measured in
`tasks\N24-FINDINGS.md`):

| state | commit | RAM |
|---|---|---|
| menu | 12.2 GB | 4.4 GB |
| in a match | 15.0-15.6 GB | 6.5-7.0 GB |
| menu after a match | 13.0-13.2 GB | 4.6-4.9 GB |

~6.7-7.4 GB of the commit is the NVIDIA driver's 32 MB blocks (sparse), 2.7 GB the loaded zones
(HMW keeps every weapon zone loaded), the rest driver/engine blocks.

## What to do on a 16 GB PC

- **Page file: system managed** (or at least 16 GB). The game needs ~16 GB of commit in a match
  on top of Windows and other programs; with the page file off or fixed small it fails with
  "out of memory". The client logs the numbers at startup (`[memory] RAM ... commit limit ...`)
  and shows one message per install if the limit looks too small (`players2\mwx-memory-warning.txt`
  remembers that it was shown).
- **Texture quality one step lower** saves about 1.6 GB of commit.
- RAM alone is not the problem: 4.4 GB at the menu and ~7 GB in a match fit 16 GB with Windows.

## Why the client cannot simply load less

HMW loads every weapon zone at startup because the Create-a-Class needs every weapon, and the
engine allows at most 9 loaded fastfiles - our 8 `mwx_*` startup zones plus the mod (a 10th stalls the next map that streams
`imagefile48`). Loading weapon zones on demand would be the only big cut (up to ~4 GB commit /
1 GB RAM) and would change HMW's design.
