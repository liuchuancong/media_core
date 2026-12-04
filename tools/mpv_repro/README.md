# mpv repro — Bilibili DASH composite audio TRACK_ATTACH_FAILED

Instruments and conclusions from the 2026-12-04 investigation of the
composite (DASH video + external audio) attach failure reported against
BV17dWx6PEEJ / cid=43457118485 (video 30080@mirrorbd, audio 30280@estgoss).

## Instruments

- `repro_dash_audio.dart` — the original single-sequence harness: drives
  libmpv-2.dll through FFI with media_kit's own init property table.
- `repro_matrix.dart` — the variant matrix. Modes: (no args) full matrix,
  `quick` A/B with full logs, `loop` A×5, `proxy` routes both essences
  through the header-logging proxy. Ground-truth instruments:
  - a local echo server printing every request header mpv puts on the wire;
  - a header-logging reverse proxy (`header_proxy.py`, port 8760,
    `http://127.0.0.1:8760/p?u=<urlencoded real URL>`) that replays mpv's
    exact request headers to the real CDN from a neutral TLS stack.
- The CDN URLs embedded verbatim come from the failing session (signatures
  expire; the file is a record, not a live repro — re-mint via `D-real`).

## Findings (the chain, in order)

1. **The URLs and the CDN rule were never the problem.** curl probes against
   the exact failing URLs: with `user-agent` + `referer` both present every
   edge answers 206; either one alone, or neither, answers 403. Both the
   mirrorbd (video) and estgoss (audio) edges enforce the same rule.
2. **mpv does send headers for external fetches** — the echo server proves
   the post-load change-list writes do reach the `audio-add` fetch (A-echo:
   uaSent + refererSent).
3. **But the writes race the fetch.** The adapter's header writes land after
   `loadfile` returns; mpv's demuxer thread can start the fetch between two
   of the three writes (clr → append UA → append referer). Caught on the
   wire: the proxy logged a request carrying `user-agent` with **no
   `referer`** — the CDN answered 403. The race hits the primary video the
   same way (observed twice: `stream: Failed to open` on the mirrorbd URL).
   Losing the race is a few-percent event when idle and far likelier when
   the host's event loop is busy — which is exactly the app's open path
   (playurl, comments, covers in flight).
4. **A failed external track never recovers on its own.** Re-issuing
   `audio-add` over the dead entry only re-selects it; mpv does not re-fetch.
   The app's second round therefore also failed, surfacing
   `TRACK_ATTACH_FAILED`.

Variant matrix summary (first run, signatures still valid):

| variant | sequence | outcome |
|---|---|---|
| A-real | headers after loadfile (app's shape, pre-fix) | NOT-ATTACHED — reproduced |
| B-real | headers before loadfile | ATTACHED @202ms |
| C-real | A + `stream-lavf-o` protocol headers | ATTACHED |
| E-real | audio URL on the video's mirror edge, A shape | ATTACHED (race won) |
| D-real | fresh signatures, B shape | ATTACHED |
| A-echo | A shape against the echo | headers were sent, complete |

## The fix (in the media_kit adapter)

Two stacked defects were found; both are fixed.

1. **The header race** (real, at a few-percent rate; the original session's
   fetch actually lost it): `onBeforeOpen` now writes the composite source's
   headers onto the player **before** `loadfile` — the first fetch (primary
   or external) sees the full set. The per-track write and the verify retry
   skip the clear-and-rebuild when `sameCompositeHeaders` says the set is
   already on the player, and `_applyTrackNetworkHeaders` reports whether the
   set landed so a refused write is never recorded as present.
2. **The blind watcher** (the reason every attach read as a failure): the
   verify polled `track-list/$i/external` and compared the answer to
   `true` — but mpv renders a flag's string form as `yes`/`no`. The watcher
   therefore never saw the track it had just attached (mpv's own log showed
   `● Audio --aid=1 … [external]` playing the whole time), removed it in the
   retry, and reported TRACK_ATTACH_FAILED, which tore down healthy
   playback. The watcher now reads `track-list` once per tick as JSON, where
   booleans are booleans.

Verification: media_kit package tests, media_core 2673 tests, plus the app
live run against the same BV (mpv trace shows the audio fetch answering 206
with both headers on the wire and the track selected).
