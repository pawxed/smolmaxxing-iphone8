# smolmaxxing on iPhone 8 (iOS 16, Dopamine roothide)

A port of [smolmaxxing](https://github.com/hyperionaidev/smolmaxxing)'s patched
llama.cpp to the iPhone 8 (A11, arm64) on iOS 16 with Dopamine roothide.

The upstream project already runs on a jailbroken iPad Air (iOS 12, A7) using
the patch in `patches/llama.cpp-ios12.patch`. This repo builds the same patched
engine for iOS 16, where `std::filesystem` exists, so the iOS 12 workaround is
not needed, and packages it for the roothide bootstrap.

## Why the iPhone 8 is a good target

| | iPad Air (2013) | iPhone 8 |
|---|---|---|
| CPU | A7, 2 cores, NEON without dotprod | A11, 6 cores (2+4), NEON |
| RAM | 1 GB | 2 GB |
| Storage | ~260 MB/s flash | NVMe, much faster |
| OS | iOS 12.5.7 | iOS 16.x |

The expert pager keeps RSS around 550-650 MB, which is what makes 8B/16B MoE
models possible on 1 GB; the iPhone has more headroom, a faster CPU and much
faster flash, so expect comfortably better speeds than the iPad's numbers
(Bonsai-1.7B was 24-26 tok/s there). Measure on the device with `tinyppl` /
`smolchat` instead of trusting estimates.

## Build

Built by GitHub Actions on a macOS runner
(`.github/workflows/build-ios.yml` -> `build-ios.sh`), because llama.cpp is not
compiled on the laptop. The artifact is `smolmaxxing-iphone8-unsigned.tar.gz`.

Pinned llama.cpp commit: `1945793e00c53f69eac0bfc89e37429a5503f12a`
(with `patches/llama.cpp-ios12.patch` applied).

## Install

1. Transfer the tarball to the phone (AirDrop/Filza/scp) and extract it, e.g.
   in Filza to `/var/mobile/smolmaxxing-iphone8`.
2. Open NewTerm (roothide) and run:

   ```sh
   cd /var/mobile/smolmaxxing-iphone8
   sh install-iphone8.sh
   ```

   This copies `smolchat`, `llama-simple`, `llama-server`, `tinyppl` to
   `/var/mobile/llama`, signs them with `ent.xml` (`platform-application`,
   `com.apple.private.security.no-container`, `get-task-allow`) using `ldid`,
   and writes `run.sh`. Install `ldid` from Sileo first if it is missing.

Dopamine roothide hides the jailbreak in a randomized root, so everything here
lives in `/var/mobile/llama` instead of the bootstrap root - no `/var/jb` paths.

## Get a model

Small GGUF files that fit a 2 GB phone:

- **Bonsai-1.7B Q1_0** (237 MiB, the everyday model):
  [prism-ml/Bonsai-1.7B-gguf](https://huggingface.co/prism-ml/Bonsai-1.7B-gguf)
- **Moon-Beam-8B-A1B** (MoE, expert pager):
  [hyperionaidev/Moon-Beam-8B-A1B-ipad-GGUF](https://huggingface.co/hyperionaidev/Moon-Beam-8B-A1B-ipad-GGUF)
- **Ling-mini-2.0** (16B MoE, expert pager):
  [hyperionaidev/Ling-mini-2.0-ipad-GGUF](https://huggingface.co/hyperionaidev/Ling-mini-2.0-ipad-GGUF)

On the phone, download the file in Safari and move it to
`/var/mobile/llama/models` with Files/Filza. Or serve the laptop's
`~/models` over the LAN and download it from the phone:

```sh
busybox httpd -f -p 8000 -h /home/makkusu/models
```

## Run

```sh
cd /var/mobile/llama
./smolchat -m models/Bonsai-1.7B-Q1_0.gguf --no-think -t 4
```

Web chat (open `http://127.0.0.1:8080` in the phone's Safari):

```sh
./smolchat -m models/Bonsai-1.7B-Q1_0.gguf --no-think -t 4 --serve 8080
```

OpenAI-compatible API (for App Store clients such as Vanta or Pelican; add
`--jinja` for tool calling):

```sh
./llama-server -m models/Bonsai-1.7B-Q1_0.gguf --host 0.0.0.0 --port 8080 --jinja -t 4 -c 2048
```

`llama-server` defaults to every core and a large context/batch, which is slower
than `smolchat` on the A11: always pass `-t 2` or `-t 4`, `-c 1024`..`-c 2048`
and `-b 64 -ub 64`.

Keep it running while you switch apps (roothide launchd daemon):

```sh
su
sh service-roothide.sh install     # Bonsai on :8080, reads $JBROOT
MODEL=/var/mobile/llama/models/mb-q2-h60-lut.gguf PORT=8090 sh service-roothide.sh install
sh service-roothide.sh remove
```

Pager/extra environment goes in `/var/mobile/llama/server.env` (see
`server.env.example`), one `KEY=VALUE` per line. With the daemon installed,
clients on the phone can use `http://127.0.0.1:8080/v1` and the server is not
suspended when you leave NewTerm.

For the paged MoE models (Moon-Beam, Ling):

```sh
GGML_MOE_PAGER=1 GGML_MOE_POOL=14 GGML_MOE_BIAS=0.03 GGML_MOE_PREFETCH=1 GGML_MOE_LFU=0.95 \
  ./smolchat -m models/mb-q2-h60-lut.gguf -c 512 -b 64 --no-think \
  --repeat-penalty 1.15 --repeat-last 256
```

`GGML_MOE_POOL` is experts kept in RAM per layer; 14 was the iPad maximum.
Lower it if iOS kills the process. `--experts N` trades quality for speed.

Threads: the A11 has 2 performance + 4 efficiency cores. `-t 4` is a good
starting point; try `-t 2` and `-t 6` and keep what is faster.

## Troubleshooting

- **Killed at launch (exit 137)**: signing/entitlements. Re-run
  `ldid -S/var/mobile/llama/ent.xml /var/mobile/llama/smolchat`.
- **Killed while loading a model**: memory. Use `-c 512 -b 64`, a smaller
  model, or a lower `GGML_MOE_POOL`.
- **`ldid: not found`**: install `ldid` from Sileo in the roothide bootstrap.
- **Slow at first**: the first prompt builds the fast output head (a few
  seconds). Copying a big model right before timing also makes runs look slow
  until the device settles.
