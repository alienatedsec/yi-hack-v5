# Ultra-fast (hardware) snapshots

Taking a still picture used to be slow and memory-hungry. The snapshot CGI
decoded a frame of the H.264 stream **in software** (ffmpeg on the camera's
ARM9 CPU), which took many seconds for a full-resolution image and could not
watermark high-resolution frames without risking out-of-memory conditions.

The camera's video chip (HiSilicon MPP) already produces a ready-made JPEG in
hardware, in a few milliseconds. This firmware can now grab that JPEG
directly with the new `hwsnap` binary instead of decoding the video by hand —
and the web CGI that serves snapshots was rewritten so it no longer wastes
time (no per-request subprocess forks) around the capture itself.

## How it works

The camera firmware (`rmm`) already configures the MPP pipeline at boot,
including two on-demand JPEG VENC channels:

| Channel | Resolution |
| ------- | ---------- |
| 2       | 1920×1080  |
| 3       | 320×192    |

`hwsnap` attaches to one of those channels (no MPP initialization of its own),
asks the encoder for the next frame and writes the JPEG to stdout. Because
the channel is shared with `rmm` (cloud/app snapshots), a concurrent request
can occasionally steal the frame — the CGI therefore retries once on failure.

## Measured performance

Yi Home 1080p (y20):

| What                        | Software (legacy) | Hardware |
| --------------------------- | ----------------- | -------- |
| One snapshot, 1920×1080     | ~22 s             | ~0.15 s  |
| One snapshot, low resolution| ~8 s              | ~0.04 s  |

## Enabling it

Open the web interface and go to **System** — the **Snapshot** option now has
three settings:

- **Enabled (software)** — the previous method (H.264 decode + re-encode).
  Reliable everywhere; slow.
- **Enabled (hardware, fast)** — the new hardware-captured JPEG. Ultra fast.
- **Disabled** — snapshot CGI returns HTTP 503.

The default is **Enabled (software)** for every model, so snapshots keep
working out of the box. Switch to the hardware option if `hwsnap` works on
your camera.

The timestamp watermark (`watermark=yes` on the snapshot URL, as before)
works in both modes: the software path applies it inside `imggrabber`, the
hardware path pipes the JPEG through the standalone `watermark` binary
(JPEG → NV12 → overlay → JPEG).

## Building `hwsnap`

`hwsnap` links against the proprietary HiSilicon MPP libraries
(`libmpi.a`, `libupvqe.a`, `libdnvqe.a`, `libVoiceEngine.a`) and headers
(`hi_comm_venc.h`, `mpi_venc.h`), which are **not** distributed in this
repository. Place the SDK under `src/hisdk/mpp/` (see
`src/hisdk/README.md` for the expected layout) before building; if it is
missing, the `hwsnap` module is **skipped** and the package still builds —
with software snapshots only.

`watermark` needs only libjpeg and is always built.

## ONVIF

The ONVIF snapshot URL (`snapurl=http://.../cgi-bin/snapshot.sh?res=...`)
is unchanged: it keeps working in every mode.

## Credits

The hardware-capture approach (and the `hwsnap`/`watermark` code) comes from
the yi-hack-v6 fork by Lino Barreca (issue #506); this is the port of that
design into yi-hack-v5's build and configuration layout.
