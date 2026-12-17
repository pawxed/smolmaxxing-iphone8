# Project Memory: smolmaxxing-iphone8

<!-- Agent-maintained. Rewrite state sections in place; append dated lines to the Log. Keep under ~200 lines. No secrets. -->

## Project
- What: port of smolmaxxing's patched llama.cpp to iPhone 8 (A11, arm64), iOS 16, Dopamine roothide
- Stack: C/C++ (llama.cpp), Theos SDK 16.5 + clang + ldid on the laptop; build runs on GitHub Actions macOS
- Root: /home/makkusu/proj/smolmaxxing-iphone8 (git, remote pawxed/smolmaxxing-iphone8, private)

## Current goal
- Extend the smolmaxxing engine for the iPhone 8 and keep the user's on-device server usable from other apps

## Status
- Built and signed: smolchat, llama-simple, llama-server, tinyppl (arm64, min iOS 16.0)
- Bundle: dist/smolmaxxing-iphone8-signed.tar.gz
- On device: installed in /var/mobile/llama, signed with ent.xml (platform-application, no-container, get-task-allow)
- Measured by user: Bonsai-1.7B Q1_0 at 42.7 tok/s on the iPhone 8
- Open: Ollama on the phone (started from a .sh) refuses native apps while Safari works; user rejects address/bind theories and wants the launcher .sh fixed; the .sh is not on this laptop
- smolchat web UI (web.h): markdown + tables + math ($...$), think bubble, text-file attachments, /search (DuckDuckGo then Wikipedia fallback), dark mode, copy buttons, transcript restore, jump-to-latest, growing textarea; page JS tested with deno (33 checks)

## Key decisions
- Never compile on this i3 laptop (machine-ops); use GitHub Actions macos-15-intel
- Repo is made public only for CI runs, private right after
- Install under /var/mobile, not /var/jb (roothide hides the bootstrap)
- Sign on the laptop with ldid (the Linux ldid can sign Mach-O), re-sign on device in install script

## Where things live
- build-ios.sh - cross-compile llama.cpp + smolchat/tinyppl for iOS
- .github/workflows/build-ios.yml - CI (macos-15-intel)
- install-iphone8.sh - on-device install + signing
- service-roothide.sh - launchd daemon for llama-server (roothide)
- ollama-fix.sh - Ollama address diagnostic/fixer for iOS
- dist/ - signed tarballs
- /tmp/opencode/smol-iphone8-artifact2 - downloaded CI artifact + staging

## Commands
- Build: push to main with repo public; gh run watch; download artifact; ldid -Sent.xml; repack
- Device: cd /var/mobile/smolmaxxing-iphone8 && sh install-iphone8.sh
- Server: ./llama-server -m models/<model>.gguf --host 0.0.0.0 --port 8080 --jinja -t 4 -c 2048

## Gotchas
- arm64 macOS hosted runners unavailable on this plan -> runs-on: macos-15-intel
- llama-server target needs LLAMA_BUILD_TOOLS=ON, LLAMA_BUILD_UI=ON, NODE_OPTIONS=--max-old-space-size=4096
- Prebuilt UI HF download 404s (version resolves to b1)
- iPhone 8: A11 has no dotprod; armv8-a baseline. Use -t 2/-t 4, never all 6 cores
- pkill does not exist on iOS; use killall or ps+kill
- llama-server defaults (all cores, big ctx/batch) are much slower than smolchat with matching flags
- Safari can only prove the static GET / handler; model requests go through the runner
- Never run global pkill/killall of labwc/foot/swayidle on this laptop
- edit tool can fail on literal think-tag strings in oldString; fall back to line-number sed or the write tool
- clang -mcpu=apple-a11: FP16 NEON + LSE atomics + CRC, no dotprod (A11 lacks it); use -mtune only if a SIGILL shows up
- smolchat: -t for generation, -tb for prompt processing (E-cores help prefill, hurt decode)

## Next steps
- Get the Ollama launcher .sh from the phone (cat it in NewTerm), patch OLLAMA_HOST=0.0.0.0:PORT + iOS-safe kill, retest
- Optional: verify llama-server from Kelivo with base URL http://127.0.0.1:8080/v1

## Log
- 2026-12-13: created repo, built smolchat for iOS 16, signed, packaged
- 2026-12-13: added llama-server (run 49147599685, success after 4 failed runs)
- 2026-12-13: added roothide service script and ollama-fix.sh
- 2026-12-14: Ollama-on-iPhone app-connect issue unresolved; no Ollama files exist on the laptop
- 2026-12-14: web.h reworked (markdown, attachments, /search); CI run 49223580283 success; new signed bundle in dist/
- 2026-12-14: UI overhaul (tables, math, dark mode, copy, restore, jump) + reasoning filter under --no-think; CI 49237191047 success; new signed bundle in dist/
- 2026-12-18: A11-specific build (-mcpu=apple-a11), -tb prompt threads, interactive QoS, pager defaults (prefetch + LFU); CI 50131225122 success; new signed bundle in dist/
- 2026-12-18: ported the TV patch's guided matmul scheduling to the generic repack path; CI 50143909474 success; new signed bundle in dist/
