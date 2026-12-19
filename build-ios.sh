#!/bin/bash
# Cross-compile smolmaxxing's patched llama.cpp + smolchat for a jailbroken
# iPhone 8 (A11, arm64) on iOS 16. Runs on macOS with Xcode; the GitHub
# Actions workflow in .github/workflows/build-ios.yml uses it.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${SDK:-$(xcrun --sdk iphoneos --show-sdk-path)}"
SRC="${LLAMA_SRC:-$HERE/third_party/llama.cpp}"
BUILD="${BUILD_DIR:-$HERE/third_party/build-ios}"
BIN="$HERE/bin"
LLAMA_COMMIT="${LLAMA_COMMIT:-1945793e00c53f69eac0bfc89e37429a5503f12a}"
MIN_IOS="${MIN_IOS:-16.0}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
PATCH="$HERE/patches/llama.cpp-ios12.patch"
MODE="${1:-all}"   # all = CLI binaries + app, app = IPA only, cli = CLI binaries only, sim = UI-only sim build

if [[ "$MODE" == "sim" ]]; then
  # UI-only simulator build for CI layout screenshots: no llama.cpp, the engine
  # entry point is a stub, so this is a one-minute Swift build.
  SDK_SIM="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  ARCH="$(uname -m)"
  BIN="$HERE/bin/Sim"
  APP_BUNDLE="$BIN/SmolChat.app"
  mkdir -p "$APP_BUNDLE"
  SIMFLAGS=(-O2 -arch "$ARCH" -isysroot "$SDK_SIM" "-mios-simulator-version-min=$MIN_IOS")
  printf 'extern "C" int smolchat_main(int, char **) { return 0; }\nextern "C" void smolchat_request_stop() {}\nextern "C" void * smolchat_engine_new(int, char **, char *, int) { return nullptr; }\nextern "C" int smolchat_engine_chat(void *, const char *, void (*)(const char *, int, void *), void *, char *, int) { return 0; }\nextern "C" void smolchat_engine_reset(void *) {}\nextern "C" void smolchat_engine_free(void *) {}\n' > "$BIN/stub_main.cpp"
  /usr/bin/clang++ "${SIMFLAGS[@]}" -std=c++17 -c "$BIN/stub_main.cpp" -o "$BIN/stub_main.o"
  /usr/bin/swiftc -target "$ARCH-apple-ios$MIN_IOS-simulator" -sdk "$SDK_SIM" -O -module-name SmolChat \
    -import-objc-header "$HERE/app/Bridging.h" \
    "$HERE/app/SmolChatApp.swift" "$HERE/app/ContentView.swift" "$HERE/app/ChatModel.swift" \
    "$HERE/app/Settings.swift" "$HERE/app/SettingsView.swift" "$HERE/app/DeviceTools.swift" "$HERE/app/History.swift" \
    "$BIN/stub_main.o" \
    -framework SwiftUI -framework UIKit -framework Foundation -lc++ \
    -o "$APP_BUNDLE/SmolChat"
  cp "$HERE/app/Info.plist" "$APP_BUNDLE/Info.plist"
  file "$APP_BUNDLE/SmolChat"
  exit 0
fi

[[ -d "$SDK" ]] || { echo "missing iOS SDK at $SDK"; exit 1; }

mkdir -p "$HERE/third_party"
if [[ ! -d "$SRC/.git" ]]; then
  git init -q "$SRC"
  git -C "$SRC" remote add origin https://github.com/ggml-org/llama.cpp
fi
git -C "$SRC" fetch -q --depth 1 origin "$LLAMA_COMMIT"
git -C "$SRC" checkout -q --detach FETCH_HEAD
if git -C "$SRC" apply --check "$PATCH" 2>/dev/null; then
  git -C "$SRC" apply "$PATCH"
elif git -C "$SRC" apply --reverse --check "$PATCH" 2>/dev/null; then
  echo "patch already applied"
else
  echo "patch does not apply to $LLAMA_COMMIT" >&2
  exit 1
fi

cmake -S "$SRC" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_IOS" \
  -DCMAKE_C_COMPILER=/usr/bin/clang \
  -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DCMAKE_MACOSX_BUNDLE=OFF \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF \
  -DCMAKE_C_FLAGS="-mcpu=apple-a11 -flto -ffast-math -fno-finite-math-only" \
  -DCMAKE_CXX_FLAGS="-mcpu=apple-a11 -flto -ffast-math -fno-finite-math-only" \
  -DGGML_METAL=OFF \
  -DGGML_ACCELERATE=OFF \
  -DGGML_BLAS=OFF \
  -DGGML_OPENMP=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=ON \
  -DLLAMA_BUILD_SERVER=ON \
  -DLLAMA_BUILD_UI=ON \
  -DLLAMA_USE_PREBUILT_UI=ON \
  -DLLAMA_BUILD_EXAMPLES=ON \
  -DLLAMA_BUILD_COMMON=ON

if [[ "$MODE" == "app" ]]; then
  # only the engine library: no server UI, no bench, no extra tools
  cmake --build "$BUILD" --target llama -j "$JOBS"
else
  cmake --build "$BUILD" --target llama-simple llama-server llama-bench -j "$JOBS"
fi

mkdir -p "$BIN"
CXXFLAGS=(-std=c++17 -O2 -DNDEBUG -arch arm64 -isysroot "$SDK" "-miphoneos-version-min=$MIN_IOS" -mcpu=apple-a11 -flto)
LIBS=("$BUILD/src/libllama.a" "$BUILD/ggml/src/libggml.a" "$BUILD/ggml/src/libggml-cpu.a" "$BUILD/ggml/src/libggml-base.a")

if [[ "$MODE" != "app" ]]; then
  /usr/bin/clang++ "${CXXFLAGS[@]}" \
    -I"$SRC/include" -I"$SRC/ggml/include" \
    "$HERE/smolchat.cpp" "${LIBS[@]}" -o "$BIN/smolchat"
  /usr/bin/clang++ "${CXXFLAGS[@]}" \
    -I"$SRC/include" -I"$SRC/ggml/include" \
    "$HERE/tinyppl.cpp" "${LIBS[@]}" -o "$BIN/tinyppl"
  cp "$BUILD/bin/llama-simple" "$BIN/llama-simple"
  cp "$BUILD/bin/llama-server" "$BIN/llama-server"
  cp "$BUILD/bin/llama-bench" "$BIN/llama-bench"
fi

if [[ "$MODE" != "cli" ]]; then
  # The TrollStore app: the same engine behind a native SwiftUI chat UI.
  APP_SRC="$HERE/app"
  APP_BUNDLE="$BIN/Payload/SmolChat.app"
  rm -rf "$BIN/Payload"
  mkdir -p "$APP_BUNDLE"
  /usr/bin/clang++ "${CXXFLAGS[@]}" -DSMOLCHAT_APP \
    -I"$SRC/include" -I"$SRC/ggml/include" \
    -c "$HERE/smolchat.cpp" -o "$BIN/smolchat_main.o"
  /usr/bin/swiftc -target "arm64-apple-ios$MIN_IOS" -sdk "$SDK" -O -module-name SmolChat \
    -import-objc-header "$APP_SRC/Bridging.h" \
    "$APP_SRC/SmolChatApp.swift" "$APP_SRC/ContentView.swift" "$APP_SRC/ChatModel.swift" \
    "$APP_SRC/Settings.swift" "$APP_SRC/SettingsView.swift" "$APP_SRC/DeviceTools.swift" "$APP_SRC/History.swift" \
    "$BIN/smolchat_main.o" "${LIBS[@]}" \
    -framework SwiftUI -framework UIKit -framework Foundation -lc++ \
    -o "$APP_BUNDLE/SmolChat"
  cp "$APP_SRC/Info.plist" "$APP_BUNDLE/Info.plist"
  cp "$APP_SRC/entitlements.plist" "$APP_BUNDLE/entitlements.plist"
  (cd "$BIN" && rm -f SmolChat-unsigned.ipa && zip -q -r SmolChat-unsigned.ipa Payload && ls -lh SmolChat-unsigned.ipa)
fi

file "$BIN"/*
