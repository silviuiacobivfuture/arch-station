# netmic: your microphone inside a Moonlight stream

Moonlight/Sunshine send the host's sound to you, but not your microphone to the host.
`netmic` adds that: while you stream a host, the mic on the machine you sit at shows up on
the host as **Network Mic**, its default microphone, so games, Discord and calls there just
use it.

```
client (you)                                     host (Sunshine)
default mic ─ parec ─▶ netmic-audio ══UDP 48002══▶ netmic-audio ─▶ "Network Mic"
                  ssh (restricted key): set-up, session key, status
```

## Using it

Nothing to do: `moonlight-stream <host>` starts it when the stream opens and it stops
when the stream closes.

| Command | What it does |
|---|---|
| `mic` (= `netmic`) | status here and on every host: which mic is sent, SENDING / idle, whether each host is RECEIVING and which apps listen |
| `netmic status here` | this machine only |
| `netmic start <host>` / `netmic stop [host]` | start / stop by hand (start only works while a stream to that host is live) |
| `netmic logs [host]` | sender log: why the mic isn't arriving |
| `netmic deploy <host>...` | set a host up, or update it after changing netmic. Re-runnable |
| `netmic setup` | on a host: (re)create the Network Mic and make it the default mic |

## Setting it up

1. **Client**: list your hosts in `~/.config/netmic/hosts` (personal, never in the repo):
   ```
   # <NAME> <address as given to moonlight-stream> <desktop user on the host> [admin login]
   GAMER  gaming-pc.lan  alice
   BOX    workbox.lan    bob    root
   ```
   The address must be written exactly as you pass it to `moonlight-stream`; that is how
   netmic recognises the stream. `[admin login]` is only needed when your normal SSH key
   can't log in as the desktop user (e.g. only `root` works); deploy then goes in as that
   login and acts as the user.
2. `netmic deploy <NAME>` for each host. It creates the client key on first use, copies
   `netmic` + `netmic-audio` to the host, authorizes the key there, creates the Network Mic
   and makes it the default mic.
3. Stream. `mic` should now say SENDING here and RECEIVING on the host.

A station built from this repo is a host out of the box: the scripts and the PipeWire
config (`~/.config/pipewire/pipewire.conf.d/net-mic.conf`) come with the dotfiles. Run
`netmic setup` once (or let `netmic deploy` from the client do it) so the mic exists
without a re-login and becomes the default.

Needs on both ends: PipeWire with `pipewire-pulse` (`parec`, `pactl`, `pw-cat`, `pw-link`)
and `python3` with the `cryptography` module (`python-cryptography`). The host must accept
UDP 48002 from the client; Sunshine firewall setups already open it (this repo's
`nftables.conf` does).

## How it stays fast, quiet and safe

- **Only during a stream.** The sender watches the Moonlight process for that host and
  exits a few seconds after the stream is gone, even if the Moonlight window hangs.
- **Self-healing.** It runs as the systemd user unit `netmic-<NAME>`, restarted 2 s after
  any failure. On the host the Network Mic is part of PipeWire's config, so it survives
  logouts, reboots and PipeWire restarts.
- **Low latency on a lossy link.** Audio is UDP, never TCP: on a VPN that drops ~1 % of
  packets, TCP stalls ~250 ms per loss. Each 10 ms packet is sent twice, 10 ms apart, so a
  single loss is recovered; a loss that still gets through costs one repeated 10 ms frame.
  The host keeps 10–20 ms queued, drops any backlog at once, and absorbs clock drift by
  dropping single samples (≤ 1 %, inaudible). End to end: roughly 30–50 ms.
- **Secure.** The SSH key is dedicated and restricted (`restrict,command="…netmic forced"`):
  it can only start a session or read status; no shell, no forwarding. Each session's audio
  is encrypted and authenticated (ChaCha20-Poly1305) with a fresh key sent over SSH, so
  nothing on the network can listen in or inject sound. The key has no passphrase because
  it must work unattended; if it leaks, all it allows is feeding that mic.

## When something is off

| Symptom | Look at |
|---|---|
| `mic` says SENDING but the host isn't RECEIVING | `netmic logs <host>`: "never received UDP" means the host's firewall blocks UDP 48002 |
| Host shows "stream is live but the mic is NOT being sent" | `netmic start <host>`; then check that the address in `hosts` matches the one Moonlight uses |
| Apps on the host don't hear you | `mic` on the host lists "apps listening"; pick **Network Mic** in the app, or `netmic setup` to make it the default again |
| Wrong microphone sent | it sends this machine's *default* mic: change it in `pavucontrol`, then `netmic stop <host>` (the stream's launcher or `netmic start` brings it back) |

Debugging: `NETMIC_DEBUG=1` on either end logs lost packets, buffer levels and rejected
packets (`netmic-audio`).
