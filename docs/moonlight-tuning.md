# Moonlight / Sunshine tuning & dynamic resolution

Operational notes for streaming a remote desktop/game with **Sunshine** (host) to
**Moonlight** (this laptop, the client). Learned the hard way; written down so we
don't re-derive it. Nothing host-specific here — addresses, users and pairing live
in `personal/`.

## Mental model: where latency comes from

End-to-end lag is a pipeline: `capture -> encode -> network -> decode -> display`.
On a good link that floor is ~30-40 ms and you can't remove it, only shave it.
Diagnose in this order — most "it lags" turns out to be the last item, not the first:

1. **Encode** — hardware NVENC with the lowest-latency preset is near-free. Only a
   problem if the host silently fell back to software x264.
2. **Network** — the usual suspect, but measure before blaming it.
3. **Client defaults** — Moonlight ships with latency-adding defaults. This is
   usually where the win is.

## Diagnosing before changing anything

All read-only. Run these before touching config.

**Confirm the host is really using hardware NVENC (not falling back):**
```sh
# in the Sunshine log on the host
grep -iE 'encoder|nvenc|fallback|software' ~/.config/sunshine/sunshine.log | tail
# want: "Found H.264 encoder: h264_nvenc" and "Creating encoder [hevc_nvenc]",
# and NO "fallback"/"software". Also check for dropped-frame / congestion warnings.
```

**Measure the network path from the client:**
```sh
ping -c 5 -i 0.2 <host>          # RTT, loss, jitter (mdev). <10 ms / 0% / <1 ms = excellent
iw dev <iface> link              # wifi: want 5 GHz, strong signal (e.g. -45 dBm), high link rate
```
If RTT is single-digit ms with 0% loss and sub-ms jitter, **the network is not your
problem** — stop looking there (a different VPN/overlay won't beat a few ms).

**Confirm the client can hardware-decode** the codec in use (HEVC/AV1). A modern
Intel/AMD/NVIDIA iGPU/GPU does; if `vainfo` shows HEVC decode profiles, decode is fine.

## Client-side latency wins (Moonlight GUI, in order of impact)

1. **V-Sync OFF** — the big one. Default-on holds every frame to the display refresh,
   adding up to one frame (~16 ms at 60 Hz) of input lag. Trade-off: occasional minor
   tearing. Turn it off first.
2. **Frame pacing OFF** — only helps on a jittery link; on a clean path it trades
   latency for smoothness you don't need.
3. **Bitrate matched to the link** — if the image looks soft, raise it (e.g. 40-50
   Mbps for 1080p60). On a fast, low-latency link this is *free sharpness with no added
   lag*; it only hurts if you overshoot the link's real throughput.
4. **Prefer HEVC** (and hardware decode) — better quality per bit = less bandwidth =
   less chance of network congestion.

Encode side is usually already optimal: lowest-latency NVENC preset, FEC left as-is on
wifi (it recovers lost packets). Don't force software encoding unless a hardware encoder
genuinely produces bad output.

## Dynamic resolution: "give me the resolution I request"

Goal: one host that serves the *right* resolution per client — native ultrawide when
you sit at the big monitor, 1080p when you connect from a 16:9 laptop — with no
letterboxing either way.

**Mechanism:** a Sunshine `global_prep_cmd` prep script (here: a `sunshine-res`
helper) that, on stream start, sets the primary output to the client's requested mode
and, on stream end, restores the previous mode:

```
global_prep_cmd = [{"do":"<path>/sunshine-res do","undo":"<path>/sunshine-res undo","elevated":"false"}]
```

Sunshine passes the client's request in the environment:
`SUNSHINE_CLIENT_WIDTH` / `SUNSHINE_CLIENT_HEIGHT` / `SUNSHINE_CLIENT_FPS`. The script:
- picks the primary connected output,
- saves the mode that's active *right now* (so undo restores exactly that, not the
  display's "preferred" mode, which on a dongle can differ),
- applies the requested `WxH@rate` if the output already lists it, else tries any rate,
  else synthesises a modeline with `gtf`/`cvt`,
- **always exits 0** so a failed mode-set never aborts the stream (it just streams the
  current mode).

Client side: set Moonlight's Resolution per host — "Native" (or an explicit WxH) is what
gets requested; the host conforms.

### Caveats that cost real time

- **Prep commands only run on a fresh app launch — not on resume.** Sunshine runs
  `do` when an app is launched and `undo` when it quits. Closing the Moonlight window
  does NOT quit the app, so the next connect is a "resume" that runs neither: the host
  silently stays at whatever resolution the *previous* client asked for (e.g. stuck at
  1080p after a laptop session, even when you now connect from the ultrawide). Fix:
  launch Moonlight with `--quit-after` (the `moonlight-stream` wrapper adds it by
  default). Quitting the "Desktop" app doesn't close games — it has no process of its
  own. To unstick a host by hand: `moonlight quit <host>`. Tell-tale sign: the prep
  script's log has no entries for recent sessions.
- **Client must ask for the right size.** Moonlight's saved resolution is one global
  value. The `moonlight-stream` wrapper passes `--resolution WxH` of the i3 output it
  is launched from, so start it from the monitor you'll watch on.

- **The proprietary NVIDIA driver can reject `xrandr --newmode`** (`RRCreateMode
  BadName`) — i.e. no on-the-fly mode synthesis. On such a host you are limited to modes
  the EDID / driver already lists. If you need a mode the panel doesn't expose (e.g. an
  ultrawide on a headless host), use a real or faked EDID that advertises it; don't rely
  on the script synthesising it.
- **Running games don't reflow to a mid-session resolution change.** A borderless game
  follows the desktop resolution *at launch*. If the desktop switches under it (because
  the prep script changed it when you connected), the game keeps its old geometry and
  you get a letterboxed / "pushed down" image — even though the desktop itself is
  correct. Fix: **connect first, then launch the game** (it adopts the current desktop
  res), or re-select the resolution once in the game's own display settings. No host
  script can reliably force a running game to reflow — don't try.
- **One head, not two.** If the host builds a second virtual head and switches to it on
  connect, Sunshine can end up capturing both outputs (doubled image) or, if a switcher
  service races the connect, collapse to no output at all. A single enabled head that
  the prep script resizes is simpler and more robust than a physical+virtual pair with a
  switcher watching connect/disconnect events.

## Quick checklist when a stream "looks wrong"

- Zoomed in / tiny / no image -> a display-switcher service or dead output on the host,
  not the encoder. Check what owns the host's outputs on connect.
- Black bars / pushed down, desktop res is correct -> the *game's* window mode, not the
  stream. Relaunch the game after connecting.
- Soft / blurry but smooth -> bitrate too low. Raise it.
- Laggy input, network measures clean -> V-Sync on. Turn it off.
- Stutter with packet loss on wifi -> bitrate too high for the link, or weak signal.
  Lower bitrate / move to 5 GHz.
