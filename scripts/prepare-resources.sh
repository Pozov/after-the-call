#!/bin/zsh
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CACHE_DIR="$PROJECT_DIR/.cache"
RESOURCE_DIR="$PROJECT_DIR/.cache-resources"
command -v cmake >/dev/null || { echo 'Install CMake (for example: brew install cmake).' >&2; exit 1; }
[[ "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon is required.' >&2; exit 1; }
mkdir -p "$CACHE_DIR" "$RESOURCE_DIR/Engines" "$RESOURCE_DIR/Models"
download() {
  local url="$1" destination="$2"
  if [[ ! -f "$destination" ]]; then
    curl --fail --location --retry 3 "$url" -o "$destination.partial"
    mv "$destination.partial" "$destination"
  fi
}
verify() { echo "$1  $2" | shasum -a 256 -c -; }
for engine in whisper llama; do
  if [[ "$engine" == whisper ]]; then version='v1.7.6'; folder='whisper.cpp-1.7.6'; else version='b6000'; folder='llama.cpp-b6000'; fi
  download "https://github.com/ggml-org/$engine.cpp/archive/refs/tags/$version.tar.gz" "$CACHE_DIR/$engine.tar.gz"
  [[ -d "$CACHE_DIR/$folder" ]] || tar -xzf "$CACHE_DIR/$engine.tar.gz" -C "$CACHE_DIR"
  if [[ "$engine" == whisper ]]; then
    cmake -S "$CACHE_DIR/$folder" -B "$CACHE_DIR/whisper-build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
  else
    cmake -S "$CACHE_DIR/$folder" -B "$CACHE_DIR/llama-build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_CURL=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
  fi
  cmake --build "$CACHE_DIR/$engine-build" --target "$engine-cli" -j 3
  cp "$CACHE_DIR/$engine-build/bin/$engine-cli" "$RESOURCE_DIR/Engines/"
done
download 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin' "$RESOURCE_DIR/Models/ggml-small-q5_1.bin"
verify 'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb' "$RESOURCE_DIR/Models/ggml-small-q5_1.bin"
download 'https://huggingface.co/Qwen/Qwen3-4B-GGUF/resolve/main/Qwen3-4B-Q4_K_M.gguf' "$RESOURCE_DIR/Models/Qwen3-4B-Q4_K_M.gguf"
verify '7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5' "$RESOURCE_DIR/Models/Qwen3-4B-Q4_K_M.gguf"
echo 'Resources ready. Run ./build.sh.'
