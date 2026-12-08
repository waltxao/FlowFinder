#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# FlowFinder Native — Rust Core Build Script
# ============================================================================
# Detects build mode (Debug/Release), runs cargo build, copies the resulting
# .dylib to the appropriate location, and handles errors gracefully.
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
RUST_DIR="$PROJECT_ROOT/rust-core"
OUTPUT_DIR="$PROJECT_ROOT/FlowFinder/FlowFinder/Libraries"

# macOS deployment target — unified minimum supported macOS version.
# 2026-12-02 M05 实测矩阵（rustc 1.96.1 Homebrew + Xcode 27 / ld-27034）：
#   DT=unset / 11.0 → cargo build --release 通过（thin / fat LTO 都能过）
#   DT=12.0 / 13.0 / 14.0 → 失败：
#     error: .../release/deps/libserde_derive-*.dylib: dlopen(...): (mis-aligned
#            LINKEDIT string pool, fileOffset=0x0024189C)
#     error: could not compile `serde` (lib)
# 即 proc-macro dylib 在 min-version >= 12.0 时会被当前 toolchain 产出坏 LINKEDIT，
# 与 target 目录所在卷、LTO 开关、opt-level 均无关（内置盘同样复现）。
# 因此这里必须停在 11.0：dylib 的 min-version 低于宿主 App 的 26.0 完全兼容。
#
# 注意：不能写成 `${MACOSX_DEPLOYMENT_TARGET:-11.0}` —— Xcode 构建阶段会把工程的
# MACOSX_DEPLOYMENT_TARGET=26.0 注入环境，`:- ` 就永远拿到 26.0 并让 release 必炸。
# 这里改为无条件钉死；确需覆盖时用专用变量 FF_RUST_DEPLOYMENT_TARGET。
export MACOSX_DEPLOYMENT_TARGET="${FF_RUST_DEPLOYMENT_TARGET:-11.0}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[OK]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

die() {
    log_error "$1"
    exit 1
}

# ---------------------------------------------------------------------------
# Cleanup trap — remove any temp files on exit (success or failure)
# ---------------------------------------------------------------------------

# Defensive: tracks temp files created during the build so they are removed
# even when the script aborts under `set -e`. Currently no temp files are
# produced, but the mechanism is in place for future use.
TMPFILE=""
cleanup() {
    local rc=$?
    if [[ -n "$TMPFILE" && -f "$TMPFILE" ]]; then
        rm -f "$TMPFILE"
    fi
    exit "$rc"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Detect build mode
# ---------------------------------------------------------------------------

BUILD_MODE="${1:-Debug}"

if [[ "$BUILD_MODE" == "Release" || "$BUILD_MODE" == "release" ]]; then
    CARGO_FLAG="--release"
    BUILD_PROFILE="release"
    log_info "Building in Release mode..."
else
    CARGO_FLAG=""
    BUILD_PROFILE="debug"
    log_info "Building in Debug mode..."
fi

# ---------------------------------------------------------------------------
# Verify environment
# ---------------------------------------------------------------------------

# Cargo may not be in PATH when invoked from Xcode build phases (sanitized
# environment). Fall back to common install locations.
if ! command -v cargo &> /dev/null; then
    for _candidate in /opt/homebrew/bin /usr/local/bin "$HOME/.cargo/bin"; do
        if [[ -x "$_candidate/cargo" ]]; then
            export PATH="$_candidate:$PATH"
            break
        fi
    done
fi

if ! command -v cargo &> /dev/null; then
    die "Rust/Cargo not found. Please install Rust: https://rustup.rs"
fi

RUST_VERSION=$(rustc --version 2>/dev/null || echo "unknown")
log_info "Rust version: $RUST_VERSION"

if [[ ! -d "$RUST_DIR" ]]; then
    die "Rust core directory not found: $RUST_DIR"
fi

if [[ ! -f "$RUST_DIR/Cargo.toml" ]]; then
    die "Cargo.toml not found in: $RUST_DIR"
fi

# ---------------------------------------------------------------------------
# Determine target architecture
# ---------------------------------------------------------------------------

ARCH=$(uname -m)
TARGET=""
if [[ "$ARCH" == "arm64" ]]; then
    TARGET="aarch64-apple-darwin"
    log_info "Target architecture: Apple Silicon (arm64)"
elif [[ "$ARCH" == "x86_64" ]]; then
    TARGET="x86_64-apple-darwin"
    log_info "Target architecture: Intel (x86_64)"
else
    log_warn "Unknown architecture: $ARCH, using default target"
    TARGET=""
fi

# ---------------------------------------------------------------------------
# Build Rust core
# ---------------------------------------------------------------------------

cd "$RUST_DIR"

if [[ -n "$TARGET" ]]; then
    log_info "Running: cargo build $CARGO_FLAG --target $TARGET"
    if ! cargo build $CARGO_FLAG --target "$TARGET"; then
        die "Cargo build failed for target $TARGET"
    fi
    BUILD_TARGET_DIR="target/$TARGET/$BUILD_PROFILE"
else
    log_info "Running: cargo build $CARGO_FLAG"
    if ! cargo build $CARGO_FLAG; then
        die "Cargo build failed"
    fi
    BUILD_TARGET_DIR="target/$BUILD_PROFILE"
fi

# M00（2026-12-02）：cargo 产物目录可外置（Makefile 导出 CARGO_TARGET_DIR）。
# 外置后 target/ 不再落在仓库里（原 2.8 GB 吃内置盘/仓库卷），只留 dylib 副本。
CARGO_TARGET_ROOT="${CARGO_TARGET_DIR:-$RUST_DIR/target}"

log_success "Rust build completed successfully"

# ---------------------------------------------------------------------------
# Find and copy the built library
# ---------------------------------------------------------------------------

DYLIB_NAME="libflowfinder_core.dylib"
STATICLIB_NAME="libflowfinder_core.a"

# BUILD_TARGET_DIR 形如 target/<triple>/<profile>，去掉前缀 target/ 后挂到 CARGO_TARGET_ROOT
CARGO_REL_DIR="${BUILD_TARGET_DIR#target/}"
DYLIB_PATH="$CARGO_TARGET_ROOT/$CARGO_REL_DIR/$DYLIB_NAME"
STATICLIB_PATH="$CARGO_TARGET_ROOT/$CARGO_REL_DIR/$STATICLIB_NAME"

if [[ ! -f "$DYLIB_PATH" ]]; then
    die "Built library not found: $DYLIB_PATH"
fi

log_info "Found library: $DYLIB_PATH"

# Create output directory if it doesn't exist
mkdir -p "$OUTPUT_DIR"

# ---------------------------------------------------------------------------
# Relink dylib from static library using Xcode ld
# ---------------------------------------------------------------------------
# Rust's default linker (rust-lld) produces dylibs with a mis-aligned LINKEDIT
# string pool that Xcode 27 beta's ld rejects with "mis-aligned LINKEDIT string
# pool" when linking the final .app. Using RUSTFLAGS to switch to Xcode ld
# breaks proc-macro dylibs (dlopen rejects them). The workaround: build
# normally with rust-lld (proc-macros work), then relink the final dylib from
# the static library (.a) using Xcode ld, which produces properly-aligned
# output. The static library contains all object files; -force_load ensures
# every object is included so all ff_* FFI symbols are exported.
if [[ ! -f "$STATICLIB_PATH" ]]; then
    die "Static library not found for relink: $STATICLIB_PATH"
fi

# Detect macOS deployment target & sysroot for the relink
RELINK_ARCH="$ARCH"  # arm64 or x86_64
RELINK_SYSROOT=""
RELINK_SDK_VERSION=""
RELINK_LD="ld"
if command -v xcrun &> /dev/null; then
    RELINK_SYSROOT="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
    RELINK_SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
    RELINK_LD="$(xcrun -find ld 2>/dev/null || echo ld)"
fi
if [[ -z "$RELINK_SYSROOT" ]]; then
    log_warn "Could not determine macOS sysroot; relink may fail"
fi

# 2026-10-18：重链接默认关闭。
# 症状：relink 产物能加载、Mach-O 校验通过，但 ff_list_dir 等调用在应用内 10s 超时
# （独立集成测试却通过）；换回 cargo 原始 dylib 立即恢复。判定为 relink 引入的
# 运行时问题（-force_load 把全部 object 打进去，怀疑重复初始化）。
# 需要验证 LINKEDIT 对齐时用 FF_RELINK=1 显式开启。
# 2026-12-02 M05 实测：Release 必须重链。rust-lld 产出的 release dylib 会被 Xcode 27 的
# ld 拒绝（`ld: mis-aligned LINKEDIT string pool, fileOffset=0x0034E90C in
# libflowfinder_core.dylib`），Debug 不受影响。故 Release 默认 FF_RELINK=1，
# Debug 仍默认 0（重链在 Debug 下曾引入 10s 超时的运行时问题，见上）。
DEFAULT_RELINK=0
if [[ "$BUILD_MODE" == "Release" || "$BUILD_MODE" == "release" ]]; then
    DEFAULT_RELINK=1
fi

if [[ "${FF_RELINK:-$DEFAULT_RELINK}" != "1" ]]; then
    cp "$DYLIB_PATH" "$OUTPUT_DIR/"
    log_success "Copied cargo-built dylib (relink disabled; set FF_RELINK=1 to relink)"
else
log_info "Relinking dylib from static library using Xcode ld ($RELINK_LD)..."
RELINK_LDFLAGS=(
    -arch "$RELINK_ARCH"
    -dylib
    -platform_version macos "$MACOSX_DEPLOYMENT_TARGET" "${RELINK_SDK_VERSION:-26.0}"
    -install_name @rpath/libflowfinder_core.dylib
    -compatibility_version 0.0.0
    -current_version 0.0.0
    -force_load "$STATICLIB_PATH"
    -liconv
    -framework CoreFoundation
    # FSEventStream* 符号在 CoreServices 中（fsevents.rs 依赖）。
    # 缺这个 framework 会让 relink 报 Undefined symbols 并回退到 rust-lld
    # 产出的未对齐 dylib（2026-10-17 定位）。
    -framework CoreServices
    -lSystem
)
if [[ -n "$RELINK_SYSROOT" ]]; then
    RELINK_LDFLAGS+=(-syslibroot "$RELINK_SYSROOT")
fi

# Relink: suppress "was built for newer macOS" warnings (harmless for our use
# case); capture real errors. Fall back to the rust-lld dylib if relink fails.
RELINK_OUTPUT=$("$RELINK_LD" "${RELINK_LDFLAGS[@]}" -o "$OUTPUT_DIR/$DYLIB_NAME" 2>&1 || true)
if echo "$RELINK_OUTPUT" | grep -qiE "error|undefined symbol"; then
    log_warn "Xcode ld relink had errors:"
    echo "$RELINK_OUTPUT" | grep -iE "error|undefined" | head -10 >&2
    log_warn "Falling back to copied dylib (may hit LINKEDIT alignment issues)"
    if ! cp "$DYLIB_PATH" "$OUTPUT_DIR/"; then
        die "Failed to copy $DYLIB_NAME (fallback)"
    fi
elif [[ -f "$OUTPUT_DIR/$DYLIB_NAME" ]]; then
    log_success "Relinked dylib from static library"
else
    die "Relink produced no output and no error was detected"
fi
fi  # FF_RELINK

# Copy static library (optional, useful for debugging)
if cp "$STATICLIB_PATH" "$OUTPUT_DIR/" 2>/dev/null; then
    log_success "Copied $STATICLIB_NAME to $OUTPUT_DIR"
else
    log_warn "Failed to copy static library (non-fatal)"
fi

# ---------------------------------------------------------------------------
# Set library permissions and codesign (for macOS)
# ---------------------------------------------------------------------------

chmod +x "$OUTPUT_DIR/$DYLIB_NAME"

if command -v codesign &> /dev/null; then
    log_info "Codesigning library..."
    if codesign --sign - --force "$OUTPUT_DIR/$DYLIB_NAME" 2>/dev/null; then
        log_success "Library codesigned successfully"
    else
        log_warn "Codesigning failed (non-fatal, may work without it)"
    fi
fi

# ---------------------------------------------------------------------------
# Verify the library
# ---------------------------------------------------------------------------

if file "$OUTPUT_DIR/$DYLIB_NAME" | grep -q "Mach-O"; then
    log_success "Library verification: valid Mach-O dynamic library"
else
    log_warn "Library verification: may not be a valid Mach-O file"
fi

# ---------------------------------------------------------------------------
# Print summary
# ---------------------------------------------------------------------------

echo ""
echo "========================================"
echo "  Build Summary"
echo "========================================"
echo "  Mode:        $BUILD_MODE"
echo "  Profile:     $BUILD_PROFILE"
echo "  Target:      ${TARGET:-default}"
echo "  Output:      $OUTPUT_DIR/$DYLIB_NAME"
echo "  Size:        $(du -h "$OUTPUT_DIR/$DYLIB_NAME" | cut -f1)"
echo "========================================"
echo ""

log_success "Rust core build completed successfully!"
exit 0
