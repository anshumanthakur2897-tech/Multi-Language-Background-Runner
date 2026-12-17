#!/usr/bin/env bash
set -eo pipefail

# =================================================================
#  ULTIMATE SECURITY FRAMEWORK v8.0 – FULL EDITION
#  Works on: Kali Laptop, Termux Host, Ubuntu Proot
#  All features: Rust core, Python wrapper, Java optional, VS Code optional,
#  Desktop shortcuts, log rotation, hardware fingerprint, anti-debug/VM
# =================================================================

VERSION="8.0.0"
BUILD_ID="$(date +%s%N | sha256sum | cut -c1-8 2>/dev/null || echo "fallback")"
export BUILD_ID

# ---------------------------- Build Lock (Termux-safe) ----------------------------
mkdir -p "$HOME/.cache"
LOCK_FILE="$HOME/.cache/secure_framework_${VERSION}.lock"
if command -v flock &>/dev/null; then
    exec 200>"$LOCK_FILE"
    if ! flock -n 200; then
        echo "Another build is running. Waiting..."
        flock 200
    fi
else
    echo "Warning: flock not found, skipping build lock"
fi

show_help() {
    cat << 'EOF'
Usage: ./builder.sh [OPTIONS]

Options:
  --help                 Show this help
  --config FILE          Config file (default: config/security.conf)
  --mode MODE            research | demo | paranoid | dev
  --security LEVEL       low | medium | high
  --language LANG        python | java | rust | all
  --no-vscode            Skip VS Code installation
  --no-loop              Disable infinite loop (Python only)
  --aggressive           Enable aggressive anti-debug (ptrace)
  --debug                Enable verbose debug logging
  --quiet                Suppress most command output
  --generate-config      Generate default config file and exit
EOF
}

# ---------------------------- Defaults ----------------------------
CONFIG_FILE="config/security.conf"
MODE="research"
SECURITY_LEVEL="medium"
LANGUAGES="all"
INSTALL_VSCODE=1
ENABLE_LOOP=1
AGGRESSIVE=0
GEN_CONFIG=0
DEBUG_MODE=0
QUIET_MODE=0
CHECK_INTERVAL=5
SMOOTHING_FACTOR=0.7
LOG_MAX_MB=10

# ---------------------------- Parse Arguments ----------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help) show_help; exit 0 ;;
        --config) CONFIG_FILE="$2"; shift 2 ;;
        --mode) MODE="$2"; shift 2 ;;
        --security) SECURITY_LEVEL="$2"; shift 2 ;;
        --language) LANGUAGES="$2"; shift 2 ;;
        --no-vscode) INSTALL_VSCODE=0; shift ;;
        --no-loop) ENABLE_LOOP=0; shift ;;
        --aggressive) AGGRESSIVE=1; shift ;;
        --debug) DEBUG_MODE=1; shift ;;
        --quiet) QUIET_MODE=1; shift ;;
        --generate-config) GEN_CONFIG=1; shift ;;
        *) echo "Unknown option: $1"; show_help; exit 1 ;;
    esac
done

# ---------------------------- Helper for quiet execution ----------------------------
run_quiet() {
    if [ "$QUIET_MODE" -eq 1 ] && [ "$DEBUG_MODE" -eq 0 ]; then
        "$@" >/dev/null 2>&1
    else
        "$@"
    fi
}

# ---------------------------- Generate Default Config ----------------------------
if [ "$GEN_CONFIG" -eq 1 ]; then
    mkdir -p config
    cat > "$CONFIG_FILE" << 'EOF'
# Security Framework v8.0 Configuration
mode = research
security_level = medium
enable_loop = true
aggressive_ptrace = false
vm_detection = true
debug_detection = true
integrity_checks = true
hardware_binding = true
log_file = security.log
log_max_size_mb = 10
log_json = true
log_console = true
languages = all
install_vscode = true
check_interval = 5
max_loop_iterations = 0
hw_salt = auto_generate
hw_salt_file = .hw_salt
debug_warn = 30
debug_critical = 70
vm_warn = 30
vm_critical = 70
smoothing_factor = 0.7
EOF
    echo "Default config written to $CONFIG_FILE"
    exit 0
fi

# ---------------------------- Absolute Path Setup ----------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
mkdir -p config logs dist

# ---------------------------- Load Config (fixed IFS) ----------------------------
if [ -f "$CONFIG_FILE" ]; then
    echo "Loading config from $CONFIG_FILE"
    while IFS='=' read -r key value; do
        [[ "$key" =~ ^[[:space:]]*# ]] && continue
        [[ -z "$key" ]] && continue
        key="$(echo "$key" | tr -d '[:space:]')"
        value="$(echo "$value" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//')"
        case "$key" in
            mode) MODE="$value" ;;
            security_level) SECURITY_LEVEL="$value" ;;
            enable_loop) [[ "$value" == "true" ]] && ENABLE_LOOP=1 || ENABLE_LOOP=0 ;;
            aggressive_ptrace) [[ "$value" == "true" ]] && AGGRESSIVE=1 || AGGRESSIVE=0 ;;
            languages) LANGUAGES="$value" ;;
            install_vscode) [[ "$value" == "true" ]] && INSTALL_VSCODE=1 || INSTALL_VSCODE=0 ;;
            log_file) LOG_FILE="$value" ;;
            log_max_size_mb) LOG_MAX_MB="$value" ;;
            check_interval) CHECK_INTERVAL="$value" ;;
            max_loop_iterations) MAX_ITERATIONS="$value" ;;
            debug_warn) DEBUG_WARN="$value" ;;
            debug_critical) DEBUG_CRIT="$value" ;;
            vm_warn) VM_WARN="$value" ;;
            vm_critical) VM_CRIT="$value" ;;
            smoothing_factor) SMOOTHING_FACTOR="$value" ;;
            hw_salt) HW_SALT="$value" ;;
            hw_salt_file) HW_SALT_FILE="$value" ;;
            *) ;;
        esac
    done < "$CONFIG_FILE"
else
    echo "No config file found. Using defaults."
fi

# ---------------------------- Salt Generation ----------------------------
SALT_FILE="${HW_SALT_FILE:-.hw_salt}"
if [ -f "$SALT_FILE" ]; then
    HW_SALT="$(cat "$SALT_FILE")"
elif [ "${HW_SALT:-auto_generate}" = "auto_generate" ]; then
    HW_SALT="$(head -c 32 /dev/urandom | base64 | tr -d '=+/' 2>/dev/null || echo "fallback_salt_${BUILD_ID}")"
    echo "$HW_SALT" > "$SALT_FILE"
    chmod 600 "$SALT_FILE"
fi
export HW_SALT

# ---------------------------- Mode overrides ----------------------------
if [ "$MODE" = "demo" ]; then
    ENABLE_LOOP=0; AGGRESSIVE=0; INSTALL_VSCODE=0
    echo "Demo mode: loop disabled, aggressive off, no VS Code"
fi
if [ "$MODE" = "paranoid" ]; then
    AGGRESSIVE=1; SECURITY_LEVEL="high"
    echo "Paranoid mode: aggressive ptrace, high thresholds"
fi
if [ "$MODE" = "dev" ]; then
    AGGRESSIVE=0; INSTALL_VSCODE=0
    echo "DEV MODE: no aggressive ptrace, hardware binding disabled, verbose logging"
fi

case "$SECURITY_LEVEL" in
    low)    DEBUG_WARN=${DEBUG_WARN:-80}; DEBUG_CRIT=${DEBUG_CRIT:-160}; VM_WARN=${VM_WARN:-80}; VM_CRIT=${VM_CRIT:-160} ;;
    medium) DEBUG_WARN=${DEBUG_WARN:-40}; DEBUG_CRIT=${DEBUG_CRIT:-80};  VM_WARN=${VM_WARN:-40}; VM_CRIT=${VM_CRIT:-80} ;;
    high)   DEBUG_WARN=${DEBUG_WARN:-20}; DEBUG_CRIT=${DEBUG_CRIT:-40};  VM_WARN=${VM_WARN:-20}; VM_CRIT=${VM_CRIT:-40} ;;
    *)      DEBUG_WARN=40; DEBUG_CRIT=80; VM_WARN=40; VM_CRIT=80 ;;
esac

# ---------------------------- Language selection ----------------------------
case "$LANGUAGES" in
    python) BUILD_PY=1; BUILD_JAVA=0; BUILD_RUST=0 ;;
    java)   BUILD_PY=0; BUILD_JAVA=1; BUILD_RUST=0 ;;
    rust)   BUILD_PY=0; BUILD_JAVA=0; BUILD_RUST=1 ;;
    all)    BUILD_PY=1; BUILD_JAVA=1; BUILD_RUST=1 ;;
    *)      BUILD_PY=1; BUILD_JAVA=1; BUILD_RUST=1 ;;
esac

# ---------------------------- Environment detection ----------------------------
IS_PROOT=0; [ -f /proc/1/status ] && grep -q proot /proc/1/status 2>/dev/null && IS_PROOT=1
IS_TERMUX=0; [ -d /data/data/com.termux ] && IS_TERMUX=1
HAS_GUI=0; [ -n "${DISPLAY:-}" ] && [ "$IS_PROOT" -eq 0 ] && HAS_GUI=1

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; CYAN='\033[0;36m'; BLUE='\033[0;34m'; NC='\033[0m'
log() { echo -e "${GREEN}[✅] $1${NC}"; }
warn() { echo -e "${YELLOW}[⚠️] $1${NC}"; }
err() { echo -e "${RED}[❌] $1${NC}"; }
info() { echo -e "${CYAN}[ℹ️] $1${NC}"; }
debug() { [ "$DEBUG_MODE" -eq 1 ] && echo -e "${BLUE}[🔍] $1${NC}"; }
header() {
    echo -e "\n${CYAN}════════════════════════════════════════════════════════════${NC}"
    echo -e "${CYAN}   $1${NC}"
    echo -e "${CYAN}════════════════════════════════════════════════════════════${NC}"
}

# Safety Banner
echo -e "${RED}╔════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${RED}║  EDUCATIONAL / DEFENSIVE SECURITY FRAMEWORK – NOT FOR MALWARE  ║${NC}"
echo -e "${RED}║  No self-destruct, no data wipe, detection + logging only.    ║${NC}"
echo -e "${RED}╚════════════════════════════════════════════════════════════════╝${NC}"
echo ""

header "Ultimate Security Framework v${VERSION} – Mode: $MODE ($SECURITY_LEVEL)"

# ---------------------------- Hardware Fingerprint (proot-safe) ----------------------------
HW_PARTS=()
if [ ! "$IS_PROOT" -eq 1 ] && [ -f /sys/class/dmi/id/product_uuid ]; then
    HW_PARTS+=("$(tr -d '\n' < /sys/class/dmi/id/product_uuid 2>/dev/null)")
fi
if [ ! "$IS_PROOT" -eq 1 ] && [ -f /etc/machine-id ]; then
    HW_PARTS+=("$(tr -d '\n' < /etc/machine-id 2>/dev/null)")
fi
if command -v lsblk >/dev/null 2>&1 && [ ! "$IS_PROOT" -eq 1 ]; then
    DISK_SER="$(lsblk -o SERIAL -n 2>/dev/null | grep -v '^$' | head -1)"
    [ -n "$DISK_SER" ] && HW_PARTS+=("$DISK_SER")
fi
if [ ${#HW_PARTS[@]} -eq 0 ]; then
    [ -f /proc/cpuinfo ] && HW_PARTS+=("$(grep -iE "model name|hardware" /proc/cpuinfo | head -2 | sha256sum | cut -c1-16 2>/dev/null || echo "unknown")")
    HW_PARTS+=("$(hostname 2>/dev/null | sha256sum | cut -c1-16 2>/dev/null || echo "unknown_host")")
    RANDOM_SALT="$(head -c16 /dev/urandom 2>/dev/null | sha256sum | cut -c1-16 || echo "fallback_salt_${BUILD_ID}")"
    HW_PARTS+=("$RANDOM_SALT")
fi
HW_ID="$(printf '%s' "${HW_PARTS[@]}" | sha256sum | cut -c1-16)"
[ "$MODE" = "dev" ] && HW_ID="dev_mode_fingerprint"
info "Hardware ID: $HW_ID"
LICENSE_KEY="v8-$(echo -n "${HW_ID}${BUILD_ID}" | sha256sum | cut -c1-16)"
debug "License key: $LICENSE_KEY"

# ---------------------------- Dependencies Installation ----------------------------
log "Installing system dependencies..."
if [ "$IS_PROOT" -eq 0 ] && [ "$IS_TERMUX" -eq 0 ]; then
    run_quiet sudo apt update
    run_quiet sudo apt install -y python3 python3-venv python3-pip python3-dev \
        build-essential clang lld rustc cargo pkg-config wget curl unzip
    [ "$BUILD_JAVA" -eq 1 ] && run_quiet sudo apt install -y default-jdk
else
    # Termux or proot
    run_quiet apt update 2>/dev/null || true
    run_quiet apt install -y python3 python3-venv python3-pip python3-dev \
        build-essential clang rustc cargo wget curl unzip 2>/dev/null || true
    [ "$BUILD_JAVA" -eq 1 ] && run_quiet apt install -y default-jdk 2>/dev/null || warn "JDK not available in proot"
fi

# PyArmor optional – isolated subshell
( set +e; pip3 install pyarmor >/dev/null 2>&1; exit 0 )
debug "PyArmor optional"

# VS Code installation (skip in proot/termux)
if [ "$INSTALL_VSCODE" -eq 1 ] && ! command -v code &>/dev/null && [ "$IS_TERMUX" -eq 0 ]; then
    log "Installing VS Code..."
    ARCH="$(uname -m)"
    case "$ARCH" in
        x86_64) VSCODE_ARCH="amd64" ;;
        aarch64) VSCODE_ARCH="arm64" ;;
        armv7l) VSCODE_ARCH="armhf" ;;
        *) VSCODE_ARCH="arm64"; warn "Unknown arch $ARCH, defaulting to arm64" ;;
    esac
    if [ "$IS_PROOT" -eq 0 ]; then
        run_quiet wget -qO- https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor > /tmp/ms.gpg
        run_quiet sudo install -D -o root -g root -m 644 /tmp/ms.gpg /etc/apt/keyrings/ms.gpg
        run_quiet echo "deb [arch=$VSCODE_ARCH signed-by=/etc/apt/keyrings/ms.gpg] https://packages.microsoft.com/repos/code stable main" | sudo tee /etc/apt/sources.list.d/vscode.list >/dev/null
        run_quiet sudo apt update && run_quiet sudo apt install -y code
    else
        warn "VS Code installation skipped in proot"
    fi
elif [ "$IS_TERMUX" -eq 1 ] && [ "$INSTALL_VSCODE" -eq 1 ]; then
    warn "VS Code not supported in Termux (no desktop). Use --no-vscode to silence."
fi

command -v cargo >/dev/null || { err "Rust/cargo not found! Install via: pkg install rust (Termux) or sudo apt install cargo (Linux)"; exit 1; }

# ---------------------------- Prepare Build Directory ----------------------------
ABS_DIST="$SCRIPT_DIR/dist"
mkdir -p "$ABS_DIST"/{python,java,rust,config,logs}
cp "$CONFIG_FILE" "$ABS_DIST/config/" 2>/dev/null || true

# ---------------------------- Rust Core Build (full version) ----------------------------
log "Building Rust core v${VERSION}..."
cd "$ABS_DIST"
cargo new --lib secure_core >/dev/null 2>&1 || true
cd secure_core

cat > Cargo.toml << 'EOF'
[package]
name = "secure_core"
version = "8.0.0"
edition = "2021"

[lib]
crate-type = ["cdylib"]
name = "secure_core"
doctest = false

[dependencies]
pyo3 = { version = "0.21", features = ["extension-module"], optional = true }
jni = { version = "0.21", optional = true }
sha2 = "0.10"
hex = "0.4"
aes-gcm = "0.10"
rand = { version = "0.8", features = ["getrandom"] }
libc = "0.2"
lazy_static = "1.4"
hmac = "0.12"
once_cell = "1.19"

[features]
default = []
pyo3 = ["dep:pyo3"]
jni = ["dep:jni"]
dev = []

[profile.release]
opt-level = 3
lto = true
strip = "symbols"
EOF

[ -f Cargo.lock ] || cargo generate-lockfile

cat > src/lib.rs << 'RUSTEOF'
//! Ultimate Security Core v8.0 – Full Edition (Proot-Compatible)
use std::env;
use std::fs;
use std::process::Command;
use std::sync::atomic::{AtomicI32, Ordering, compiler_fence};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use once_cell::sync::Lazy;
use sha2::{Sha256, Digest};
use hmac::{Hmac, Mac};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use aes_gcm::aead::{Aead, KeyInit};
use rand::rngs::OsRng;
use rand::RngCore;

const ABI_VERSION: u32 = 8;

lazy_static::lazy_static! {
    static ref DEBUG_WARN: u32 = env::var("DEBUG_WARN").unwrap_or("40".to_string()).parse().unwrap_or(40);
    static ref DEBUG_CRIT: u32 = env::var("DEBUG_CRIT").unwrap_or("80".to_string()).parse().unwrap_or(80);
    static ref VM_WARN: u32 = env::var("VM_WARN").unwrap_or("40").parse().unwrap_or(40);
    static ref VM_CRIT: u32 = env::var("VM_CRIT").unwrap_or("80").parse().unwrap_or(80);
    static ref SMOOTHING_FACTOR: f32 = env::var("SMOOTHING_FACTOR").unwrap_or("0.7".to_string()).parse().unwrap_or(0.7);
    static ref DEV_MODE: bool = env::var("DEV_MODE").map(|v| v == "1" || v == "true").unwrap_or(false);
    static ref HW_SALT: String = env::var("HW_SALT").unwrap_or_else(|| "fallback_salt_v8".to_string());
    static ref AGGRESSIVE: bool = env::var("AGGRESSIVE_PTRACE").map(|v| v == "1" || v == "true").unwrap_or(false);
}

fn random_nonce() -> [u8; 12] {
    let mut nonce = [0u8; 12];
    OsRng.fill_bytes(&mut nonce);
    let pid = std::process::id();
    let time = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos() as u32;
    nonce[0] ^= (pid >> 24) as u8;
    nonce[1] ^= (pid >> 16) as u8;
    nonce[2] ^= (pid >> 8) as u8;
    nonce[3] ^= pid as u8;
    nonce[4] ^= (time >> 24) as u8;
    nonce[5] ^= (time >> 16) as u8;
    nonce[6] ^= (time >> 8) as u8;
    nonce[7] ^= time as u8;
    nonce
}

#[cfg(target_arch = "x86_64")]
fn rdtscp_serialized() -> u64 {
    compiler_fence(Ordering::SeqCst);
    unsafe {
        let mut _eax: u32;
        let mut _ebx: u32;
        let mut _ecx: u32;
        let mut _edx: u32;
        std::arch::asm!(
            "cpuid",
            "rdtscp",
            "shl rdx, 32",
            "or rax, rdx",
            lateout("rax") _eax,
            lateout("rbx") _ebx,
            lateout("rcx") _ecx,
            lateout("rdx") _edx,
            out("rdi") _,
            options(nostack, preserves_flags)
        );
        ((_edx as u64) << 32) | (_eax as u64)
    }
}

#[cfg(target_arch = "aarch64")]
fn rdtscp_serialized() -> u64 {
    compiler_fence(Ordering::SeqCst);
    unsafe {
        let mut val: u64;
        std::arch::asm!(
            "mrs {}, cntvct_el0",
            "isb",
            out(reg) val,
            options(nostack, preserves_flags)
        );
        val
    }
}

#[cfg(not(any(target_arch = "x86_64", target_arch = "aarch64")))]
fn rdtscp_serialized() -> u64 {
    compiler_fence(Ordering::SeqCst);
    Instant::now().elapsed().as_nanos() as u64
}

fn calibrate_baseline() -> u64 {
    let mut samples = Vec::with_capacity(7);
    for _ in 0..7 {
        let start = rdtscp_serialized();
        let mut sum = 0u64;
        for _ in 0..500000 { sum = sum.wrapping_add(1); }
        let end = rdtscp_serialized();
        samples.push(end.saturating_sub(start));
    }
    samples.sort();
    samples[samples.len() / 2]
}

static BASELINE_CYCLES: Lazy<u64> = Lazy::new(calibrate_baseline);

fn timing_score() -> u32 {
    let start = rdtscp_serialized();
    let mut sum = 0u64;
    for _ in 0..500000 { sum = sum.wrapping_add(1); }
    let end = rdtscp_serialized();
    let cycles = end.saturating_sub(start);
    let baseline = *BASELINE_CYCLES;
    if baseline == 0 { return 0; }
    let ratio = cycles as f64 / baseline as f64;
    if ratio > 2.5 { 40 }
    else if ratio > 1.8 { 20 }
    else { 0 }
}

fn raw_debug_score() -> u32 {
    if *DEV_MODE { return 0; }
    let mut score = timing_score();
    if *AGGRESSIVE {
        unsafe {
            let ret = libc::ptrace(libc::PTRACE_TRACEME, 0, 0, 0);
            if ret == -1 {
                let errno_ptr = libc::__errno_location();
                if !errno_ptr.is_null() {
                    let errno = *errno_ptr;
                    if errno != libc::EPERM && errno != libc::EACCES && errno != libc::EINVAL && errno != libc::ENOSYS {
                        score += 80;
                    }
                }
            }
        }
    }
    if let Ok(status) = fs::read_to_string("/proc/self/status") {
        for line in status.lines() {
            if line.starts_with("TracerPid:") {
                if let Some(pid_str) = line.split_whitespace().nth(1) {
                    if pid_str.parse::<i32>().unwrap_or(0) > 0 {
                        score += 50;
                        break;
                    }
                }
            }
        }
    }
    if let Ok(stat) = fs::read_to_string("/proc/self/stat") {
        let parts: Vec<&str> = stat.split_whitespace().collect();
        if parts.len() > 3 {
            if let Ok(parent) = parts[3].parse::<i32>() {
                if parent > 1 {
                    let comm_path = format!("/proc/{}/comm", parent);
                    let exe_path = format!("/proc/{}/exe", parent);
                    let debuggers = ["gdb", "lldb", "strace", "ltrace", "radare2", "ghidra", "rr", "valgrind", "perf", "gdbserver"];
                    if let Ok(name) = fs::read_to_string(&comm_path) {
                        if debuggers.iter().any(|&d| name.contains(d)) { score += 60; }
                    }
                    if let Ok(exe) = fs::read_link(&exe_path) {
                        let exe_str = exe.to_string_lossy().to_lowercase();
                        if debuggers.iter().any(|&d| exe_str.contains(d)) { score += 60; }
                    }
                }
            }
        }
    }
    for var in &["LD_PRELOAD", "PYTHONINSPECT", "PYTHONBREAKPOINT", "MALLOC_CHECK_"] {
        if env::var(var).is_ok() { score += 20; }
    }
    if let Ok(output) = Command::new("ps").args(&["aux"]).output() {
        if let Ok(out) = String::from_utf8(output.stdout) {
            if out.contains("jdwp") || out.contains("-agentlib:jdwp") { score += 40; }
        }
    }
    score.min(100)
}

fn raw_vm_score() -> u32 {
    if *DEV_MODE { return 0; }
    let mut score = 0u32;
    let mut indicators = 0u32;
    if let Ok(product) = fs::read_to_string("/sys/class/dmi/id/product_name") {
        let p = product.to_lowercase();
        if p.contains("vmware") { score += 40; indicators += 1; }
        if p.contains("virtualbox") { score += 40; indicators += 1; }
        if p.contains("kvm") || p.contains("qemu") { score += 30; indicators += 1; }
        if p.contains("xen") { score += 50; indicators += 1; }
    }
    if let Ok(vendor) = fs::read_to_string("/sys/class/dmi/id/sys_vendor") {
        let v = vendor.to_lowercase();
        if v.contains("microsoft") && score == 0 { /* WSL, ignore */ }
        else if v.contains("virtualbox") || v.contains("vmware") || v.contains("qemu") {
            score += 25; indicators += 1;
        }
    }
    if let Ok(cpuinfo) = fs::read_to_string("/proc/cpuinfo") {
        if cpuinfo.to_lowercase().contains("hypervisor") { score += 30; indicators += 1; }
    }
    if fs::metadata("/.dockerenv").is_ok() { score += 50; indicators += 1; }
    if env::var("container").is_ok() { score += 30; indicators += 1; }
    let max_score = match indicators {
        0 => 0,
        1 => 50,
        2 => 75,
        _ => 100,
    };
    score.min(max_score)
}

static LAST_DEBUG_SCORE: AtomicI32 = AtomicI32::new(-1);
static LAST_VM_SCORE: AtomicI32 = AtomicI32::new(-1);

fn smooth_debug_score(raw: u32) -> u32 {
    loop {
        let old = LAST_DEBUG_SCORE.load(Ordering::Relaxed);
        let new_f = if old == -1 {
            raw as f32
        } else {
            (old as f32) * *SMOOTHING_FACTOR + (raw as f32) * (1.0 - *SMOOTHING_FACTOR)
        };
        let new_i = new_f.round() as i32;
        if old == -1 {
            match LAST_DEBUG_SCORE.compare_exchange(-1, new_i, Ordering::Relaxed, Ordering::Relaxed) {
                Ok(_) => break new_f.round() as u32,
                Err(_) => continue,
            }
        } else {
            LAST_DEBUG_SCORE.store(new_i, Ordering::Relaxed);
            break new_f.round() as u32;
        }
    }
}

fn smooth_vm_score(raw: u32) -> u32 {
    loop {
        let old = LAST_VM_SCORE.load(Ordering::Relaxed);
        let new_f = if old == -1 {
            raw as f32
        } else {
            (old as f32) * *SMOOTHING_FACTOR + (raw as f32) * (1.0 - *SMOOTHING_FACTOR)
        };
        let new_i = new_f.round() as i32;
        if old == -1 {
            match LAST_VM_SCORE.compare_exchange(-1, new_i, Ordering::Relaxed, Ordering::Relaxed) {
                Ok(_) => break new_f.round() as u32,
                Err(_) => continue,
            }
        } else {
            LAST_VM_SCORE.store(new_i, Ordering::Relaxed);
            break new_f.round() as u32;
        }
    }
}

fn calc_debug_score() -> u32 { smooth_debug_score(raw_debug_score()) }
fn calc_vm_score() -> u32 { smooth_vm_score(raw_vm_score()) }

fn hw_fingerprint() -> String {
    if *DEV_MODE { return "dev_mode_fingerprint".to_string(); }
    let mut parts = Vec::new();
    if let Ok(uuid) = fs::read_to_string("/sys/class/dmi/id/product_uuid") {
        parts.push(uuid.trim().to_string());
    }
    if let Ok(mid) = fs::read_to_string("/etc/machine-id") {
        parts.push(mid.trim().to_string());
    }
    if let Ok(disks) = fs::read_dir("/dev/disk/by-id") {
        for entry in disks.flatten() {
            let name = entry.file_name().into_string().unwrap_or_default();
            if name.contains("ata-") || name.contains("nvme-") {
                parts.push(name);
                break;
            }
        }
    }
    if parts.is_empty() {
        if let Ok(cpu) = fs::read_to_string("/proc/cpuinfo") {
            parts.push(cpu.lines().take(5).collect::<String>());
        }
        parts.push(env::var("HOSTNAME").unwrap_or_default());
        parts.push(env::var("USER").unwrap_or_default());
    }
    parts.push(HW_SALT.clone());
    let combined = parts.join("|");
    let mut hasher = Sha256::new();
    hasher.update(combined.as_bytes());
    hex::encode(hasher.finalize())
}

fn derive_key(context: &[u8]) -> [u8; 32] {
    let fp = hw_fingerprint();
    let salt = HW_SALT.as_bytes();
    let mut key = [0u8; 32];
    let mut mac = Hmac::<Sha256>::new_from_slice(salt).expect("HMAC init");
    mac.update(fp.as_bytes());
    mac.update(context);
    let result = mac.finalize().into_bytes();
    key.copy_from_slice(&result);
    for _ in 0..10000 {
        let mut mac = Hmac::<Sha256>::new_from_slice(salt).expect("HMAC init");
        mac.update(&key);
        let result = mac.finalize().into_bytes();
        key.copy_from_slice(&result);
    }
    key
}

pub fn derive_encryption_key() -> [u8; 32] { derive_key(b"encrypt_v8") }
pub fn derive_integrity_key() -> [u8; 32] { derive_key(b"integrity_v8") }

pub fn encrypt_aes(data: &[u8]) -> Result<Vec<u8>, String> {
    if data.is_empty() { return Ok(vec![]); }
    let key = derive_encryption_key();
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key));
    let nonce_bytes = random_nonce();
    let nonce = Nonce::from_slice(&nonce_bytes);
    match cipher.encrypt(nonce, data) {
        Ok(ciphertext) => {
            let mut result = nonce_bytes.to_vec();
            result.extend_from_slice(&ciphertext);
            Ok(result)
        }
        Err(e) => Err(format!("AES encryption failed: {:?}", e)),
    }
}

pub fn decrypt_aes(encrypted: &[u8]) -> Result<Vec<u8>, String> {
    if encrypted.len() < 12 { return Err("Ciphertext too short".to_string()); }
    let key = derive_encryption_key();
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key));
    let (nonce_bytes, ciphertext) = encrypted.split_at(12);
    let nonce = Nonce::from_slice(nonce_bytes);
    match cipher.decrypt(nonce, ciphertext) {
        Ok(plain) => Ok(plain),
        Err(e) => Err(format!("AES decryption failed: {:?}", e)),
    }
}

#[no_mangle]
pub extern "C" fn secure_sum(a: i32, b: i32) -> i32 {
    let ds = calc_debug_score();
    let vs = calc_vm_score();
    if ds > *DEBUG_CRIT || vs > *VM_CRIT { return 0; }
    a.checked_add(b).unwrap_or(0)
}
#[no_mangle]
pub extern "C" fn debug_score() -> i32 { calc_debug_score() as i32 }
#[no_mangle]
pub extern "C" fn vm_score() -> i32 { calc_vm_score() as i32 }
#[no_mangle]
pub extern "C" fn get_abi_version() -> u32 { ABI_VERSION }

#[no_mangle]
pub extern "C" fn get_hw_id(out: *mut u8, max_len: usize) -> usize {
    if out.is_null() || max_len == 0 { return 0; }
    let fp = hw_fingerprint();
    let b = fp.as_bytes();
    let len = std::cmp::min(b.len(), max_len);
    unsafe { std::ptr::copy_nonoverlapping(b.as_ptr(), out, len); }
    len
}
#[no_mangle]
pub extern "C" fn encrypt_checksum(data: *const u8, data_len: usize, out: *mut u8, out_len: usize) -> usize {
    if data.is_null() || out.is_null() || out_len == 0 { return 0; }
    let slice = unsafe { std::slice::from_raw_parts(data, data_len) };
    match encrypt_aes(slice) {
        Ok(enc) => {
            let len = std::cmp::min(enc.len(), out_len);
            unsafe { std::ptr::copy_nonoverlapping(enc.as_ptr(), out, len); }
            len
        }
        Err(_) => 0,
    }
}
#[no_mangle]
pub extern "C" fn decrypt_checksum(data: *const u8, data_len: usize, out: *mut u8, out_len: usize) -> usize {
    if data.is_null() || out.is_null() || out_len == 0 { return 0; }
    let slice = unsafe { std::slice::from_raw_parts(data, data_len) };
    match decrypt_aes(slice) {
        Ok(dec) => {
            let len = std::cmp::min(dec.len(), out_len);
            unsafe { std::ptr::copy_nonoverlapping(dec.as_ptr(), out, len); }
            len
        }
        Err(_) => 0,
    }
}

#[cfg(feature = "pyo3")]
use pyo3::prelude::*;
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_secure_sum(a: i32, b: i32) -> i32 { secure_sum(a, b) }
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_debug_score() -> i32 { calc_debug_score() as i32 }
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_vm_score() -> i32 { calc_vm_score() as i32 }
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_hw_fingerprint() -> String { hw_fingerprint() }
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_encrypt_checksum(data: Vec<u8>) -> PyResult<Vec<u8>> {
    encrypt_aes(&data).map_err(|e| pyo3::exceptions::PyRuntimeError::new_err(e))
}
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_decrypt_checksum(data: Vec<u8>) -> PyResult<Vec<u8>> {
    decrypt_aes(&data).map_err(|e| pyo3::exceptions::PyRuntimeError::new_err(e))
}
#[cfg(feature = "pyo3")]
#[pyfunction]
fn py_abi_version() -> u32 { ABI_VERSION }
#[cfg(feature = "pyo3")]
#[pymodule]
fn secure_core(_py: Python, m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_function(wrap_pyfunction!(py_secure_sum, m)?)?;
    m.add_function(wrap_pyfunction!(py_debug_score, m)?)?;
    m.add_function(wrap_pyfunction!(py_vm_score, m)?)?;
    m.add_function(wrap_pyfunction!(py_hw_fingerprint, m)?)?;
    m.add_function(wrap_pyfunction!(py_encrypt_checksum, m)?)?;
    m.add_function(wrap_pyfunction!(py_decrypt_checksum, m)?)?;
    m.add_function(wrap_pyfunction!(py_abi_version, m)?)?;
    Ok(())
}

#[cfg(feature = "jni")]
use jni::objects::{JClass, JString};
#[cfg(feature = "jni")]
use jni::JNIEnv;
#[cfg(feature = "jni")]
#[no_mangle]
pub extern "system" fn Java_com_secure_core_NativeBridge_secureSum(mut env: JNIEnv, _class: &JClass, a: i32, b: i32) -> i32 {
    secure_sum(a, b)
}
#[cfg(feature = "jni")]
#[no_mangle]
pub extern "system" fn Java_com_secure_core_NativeBridge_debugScore(mut env: JNIEnv, _class: &JClass) -> i32 {
    calc_debug_score() as i32
}
#[cfg(feature = "jni")]
#[no_mangle]
pub extern "system" fn Java_com_secure_core_NativeBridge_vmScore(mut env: JNIEnv, _class: &JClass) -> i32 {
    calc_vm_score() as i32
}
#[cfg(feature = "jni")]
#[no_mangle]
pub extern "system" fn Java_com_secure_core_NativeBridge_getHwId(mut env: JNIEnv, _class: &JClass) -> JString {
    env.new_string(&hw_fingerprint()).unwrap_or_else(|_| env.new_string("error").unwrap())
}
RUSTEOF

BUILD_STATUS=0
(
    set -e
    export DEBUG_WARN="${DEBUG_WARN:-40}"
    export DEBUG_CRIT="${DEBUG_CRIT:-80}"
    export VM_WARN="${VM_WARN:-40}"
    export VM_CRIT="${VM_CRIT:-80}"
    export SMOOTHING_FACTOR="${SMOOTHING_FACTOR:-0.7}"
    export HW_SALT="${HW_SALT}"
    [ "$AGGRESSIVE" -eq 1 ] && export AGGRESSIVE_PTRACE=1
    [ "$MODE" = "dev" ] && export DEV_MODE=1
    FEATURES=""
    [ "$BUILD_PY" -eq 1 ] && FEATURES="pyo3"
    [ "$BUILD_JAVA" -eq 1 ] && FEATURES="${FEATURES:+$FEATURES,}jni"
    if [ -n "$FEATURES" ]; then
        cargo build --release --locked --features "$FEATURES"
    else
        cargo build --release --locked
    fi
) || BUILD_STATUS=$?

if [ "$BUILD_STATUS" -ne 0 ]; then
    err "Rust build failed with status $BUILD_STATUS"
    exit 1
fi

if [ "$BUILD_PY" -eq 1 ]; then
    mkdir -p "$ABS_DIST/python"
    cp target/release/libsecure_core.so "$ABS_DIST/python/secure_core.so"
fi
cd "$SCRIPT_DIR"

# ---------------------------- Python Wrapper (full) ----------------------------
if [ "$BUILD_PY" -eq 1 ]; then
    log "Building Python wrapper v${VERSION}..."
    mkdir -p "$ABS_DIST/python"

    cat > "$ABS_DIST/python/app.py" << 'PYEOF'
#!/usr/bin/env python3
"""Ultimate Security Framework v8.0 – Full Python Wrapper."""
import os, sys, time, json, hashlib, fcntl
import secure_core

_LIB_DIR = os.path.dirname(os.path.abspath(__file__))
if 'LD_LIBRARY_PATH' in os.environ:
    os.environ['LD_LIBRARY_PATH'] = _LIB_DIR + ':' + os.environ['LD_LIBRARY_PATH']
else:
    os.environ['LD_LIBRARY_PATH'] = _LIB_DIR

try:
    import secure_core
except ImportError as e:
    print(f"ERROR: Failed to load secure_core: {e}")
    sys.exit(1)

EXPECTED_ABI = 8
actual_abi = secure_core.py_abi_version()
if actual_abi != EXPECTED_ABI:
    print(f"ABI mismatch: {actual_abi} vs {EXPECTED_ABI}")
    sys.exit(1)

LOOP_INTERVAL = float(os.environ.get("SECURITY_CHECK_INTERVAL", 5))
LOG_FILE = os.environ.get("SECURITY_LOG_FILE", "security.log")
LOG_MAX_BYTES = int(os.environ.get("SECURITY_LOG_MAX_MB", 10)) * 1024 * 1024
DEV_MODE = os.environ.get("DEV_MODE", "0") == "1"
MAX_ITERATIONS = int(os.environ.get("MAX_LOOP_ITERATIONS", 0))

def rotate_log():
    if not os.path.exists(LOG_FILE): return
    try:
        if os.path.getsize(LOG_FILE) <= LOG_MAX_BYTES: return
        with open(LOG_FILE, 'a') as f:
            fcntl.flock(f.fileno(), fcntl.LOCK_EX)
            try:
                if os.path.getsize(LOG_FILE) > LOG_MAX_BYTES:
                    os.rename(LOG_FILE, LOG_FILE+".old")
            finally:
                fcntl.flock(f.fileno(), fcntl.LOCK_UN)
    except: pass

def load_checksums():
    chk = {}
    try:
        with open("checksums.enc", "rb") as f:
            enc = f.read()
        dec = secure_core.py_decrypt_checksum(enc)
        if dec.startswith(b'V8\n'): dec = dec[3:]
        for line in dec.decode().splitlines():
            parts = line.strip().split()
            if len(parts)==2: chk[parts[1]] = parts[0]
    except: pass
    return chk

checksums = load_checksums()
def verify(path, exp):
    try:
        full = os.path.realpath(os.path.join(_LIB_DIR, path))
        if not full.startswith(os.path.realpath(_LIB_DIR)):
            print(f"Path traversal: {path}")
            if not DEV_MODE: sys.exit(1)
            return
        with open(full,"rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != exp:
                print(f"Integrity fail: {path}")
                if not DEV_MODE: sys.exit(1)
    except: sys.exit(1)

exp_self = checksums.get("app.py")
if exp_self: verify("app.py", exp_self)
exp_lib = checksums.get("secure_core.so")
if exp_lib: verify("secure_core.so", exp_lib)

HW_ID = secure_core.py_hw_fingerprint()
expected_hw = checksums.get("hw_fingerprint","")
if not DEV_MODE and expected_hw and HW_ID != expected_hw:
    print("Hardware mismatch")
    sys.exit(1)

def log_event(typ, det):
    rotate_log()
    try:
        with open(LOG_FILE,"a") as f:
            f.write(json.dumps({"time":time.time(),"type":typ,"details":det})+"\n")
    except: pass

def print_status():
    ds = secure_core.py_debug_score()
    vs = secure_core.py_vm_score()
    print(f"Debug: {ds}, VM: {vs}, HW: {secure_core.py_hw_fingerprint()[:16]}...")
    return ds, vs

if LOOP_INTERVAL <= 0:
    print("One‑shot security check")
    ds, vs = print_status()
    if ds>0 or vs>0: log_event("THREAT",f"debug={ds} vm={vs}")
    print(f"Sum: {secure_core.py_secure_sum(10,20)}")
    sys.exit(0)

print(f"Monitor (interval {LOOP_INTERVAL}s)")
iter = 0
next_time = time.monotonic()
try:
    while True:
        iter += 1
        if MAX_ITERATIONS>0 and iter>MAX_ITERATIONS: break
        ds, vs = print_status()
        print(f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] Iter {iter}")
        if ds>30 or vs>30: log_event("THREAT",f"debug={ds} vm={vs}")
        next_time += LOOP_INTERVAL
        sleep_time = next_time - time.monotonic()
        if sleep_time>0: time.sleep(sleep_time)
        else: next_time = time.monotonic()
except KeyboardInterrupt:
    print("\nStopped")
PYEOF

    chmod +x "$ABS_DIST/python/app.py"

    if [ "$DEBUG_MODE" -eq 0 ] && command -v pyarmor >/dev/null 2>&1 && [ "$IS_TERMUX" -eq 0 ]; then
        (cd "$ABS_DIST/python" && pyarmor gen --output dist_obf app.py >/dev/null 2>&1) && {
            cp "$ABS_DIST/python/dist_obf/app.py" "$ABS_DIST/python/app_obf.py"
            mv "$ABS_DIST/python/app_obf.py" "$ABS_DIST/python/app.py"
            rm -rf "$ABS_DIST/python/dist_obf"
        } || true
    fi

    cd "$ABS_DIST/python"
    TMP="checksums.txt.tmp"
    { printf 'V8\n'; sha256sum app.py secure_core.so; echo "$HW_ID  hw_fingerprint"; echo "$LICENSE_KEY  license"; } > "$TMP"
    python3 -c "
import secure_core
with open('$TMP','rb') as f: enc = secure_core.py_encrypt_checksum(f.read())
with open('checksums.enc','wb') as f: f.write(enc) if enc else None
" 2>/dev/null || cp "$TMP" checksums.enc
    rm -f "$TMP"
    cd "$SCRIPT_DIR"

    cat > "$ABS_DIST/python/run_python.sh" << 'PYRUN'
#!/bin/bash
set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
export DEBUG_WARN="${DEBUG_WARN:-40}"
export DEBUG_CRIT="${DEBUG_CRIT:-80}"
export VM_WARN="${VM_WARN:-40}"
export VM_CRIT="${VM_CRIT:-80}"
export SMOOTHING_FACTOR="${SMOOTHING_FACTOR:-0.7}"
export HW_SALT="${HW_SALT:-}"
export SECURITY_CHECK_INTERVAL="${SECURITY_CHECK_INTERVAL:-5}"
export SECURITY_LOG_FILE="${SECURITY_LOG_FILE:-security.log}"
export SECURITY_LOG_MAX_MB="${SECURITY_LOG_MAX_MB:-10}"
export MAX_LOOP_ITERATIONS="${MAX_LOOP_ITERATIONS:-0}"
[ -n "$AGGRESSIVE_PTRACE" ] && export AGGRESSIVE_PTRACE=1
[ -n "$DEV_MODE" ] && export DEV_MODE=1
export LD_LIBRARY_PATH="$PWD:${LD_LIBRARY_PATH:-}"
exec python3 -I app.py
PYRUN
    chmod +x "$ABS_DIST/python/run_python.sh"
    log "Python wrapper built"
fi

# ---------------------------- Java Wrapper (optional) ----------------------------
if [ "$BUILD_JAVA" -eq 1 ]; then
    log "Building Java wrapper..."
    mkdir -p "$ABS_DIST/java/lib" "$ABS_DIST/java/src/com/secure/core"
    cp "$ABS_DIST/secure_core/target/release/libsecure_core.so" "$ABS_DIST/java/lib/libsecure_core.so" 2>/dev/null || warn "Rust lib not found"
    cat > "$ABS_DIST/java/src/com/secure/core/NativeBridge.java" << 'JAVA'
package com.secure.core;
public class NativeBridge {
    static { System.loadLibrary("secure_core"); }
    public static native int secureSum(int a, int b);
    public static native int debugScore();
    public static native int vmScore();
    public static native String getHwId();
}
JAVA
    cat > "$ABS_DIST/java/src/com/secure/core/SecureApp.java" << 'JAVA'
package com.secure.core;
public class SecureApp {
    public static void main(String[] args) {
        System.out.println("Java Security v8.0");
        System.out.println("Debug: " + NativeBridge.debugScore());
        System.out.println("VM: " + NativeBridge.vmScore());
        System.out.println("HW: " + NativeBridge.getHwId().substring(0,16));
        System.out.println("Sum: " + NativeBridge.secureSum(10,20));
    }
}
JAVA
    ( cd "$ABS_DIST/java"; javac -d . src/com/secure/core/*.java 2>/dev/null; jar cvfe SecureApp.jar com.secure.core.SecureApp com/secure/core/*.class >/dev/null 2>&1 )
    cat > "$ABS_DIST/java/run_java.sh" << 'JAVARUN'
#!/bin/bash
cd "$(dirname "$0")"
export LD_LIBRARY_PATH="$PWD/lib:${LD_LIBRARY_PATH:-}"
java -jar SecureApp.jar
JAVARUN
    chmod +x "$ABS_DIST/java/run_java.sh"
    log "Java wrapper built"
fi

# ---------------------------- Rust Standalone (optional) ----------------------------
if [ "$BUILD_RUST" -eq 1 ]; then
    log "Building Rust standalone binary..."
    mkdir -p "$ABS_DIST/rust/src"
    cat > "$ABS_DIST/rust/src/main.rs" << 'RSMAIN'
use std::fs;
fn debug_score() -> i32 {
    let mut score = 0;
    if let Ok(status) = fs::read_to_string("/proc/self/status") {
        for line in status.lines() {
            if line.starts_with("TracerPid:") {
                if let Some(pid) = line.split_whitespace().nth(1) {
                    if pid.parse::<i32>().unwrap_or(0) > 0 { score += 50; break; }
                }
            }
        }
    }
    score.min(100)
}
fn vm_score() -> i32 {
    if let Ok(product) = fs::read_to_string("/sys/class/dmi/id/product_name") {
        let p = product.to_lowercase();
        if p.contains("vmware") || p.contains("virtualbox") { return 40; }
        else if p.contains("kvm") || p.contains("qemu") { return 30; }
    }
    if fs::metadata("/.dockerenv").is_ok() { return 50; }
    0
}
fn main() {
    println!("Rust Security v8.0");
    println!("Debug: {}", debug_score());
    println!("VM: {}", vm_score());
    println!("Sum: {}", 10i32.checked_add(20).unwrap_or(0));
}
RSMAIN
    cat > "$ABS_DIST/rust/Cargo.toml" << 'EOF'
[package]
name = "secure_rust_app"
version = "8.0.0"
edition = "2021"
[profile.release]
opt-level = 3
lto = true
strip = true
EOF
    ( cd "$ABS_DIST/rust"; cargo build --release --locked 2>/dev/null )
    cp "$ABS_DIST/rust/target/release/secure_rust_app" "$ABS_DIST/rust/" 2>/dev/null || true
    chmod +x "$ABS_DIST/rust/secure_rust_app" 2>/dev/null || true
    log "Rust binary built"
fi

# ---------------------------- Desktop Shortcuts (real Kali only) ----------------------------
if [ "$HAS_GUI" -eq 1 ] && [ "$IS_TERMUX" -eq 0 ] && [ "$IS_PROOT" -eq 0 ]; then
    log "Creating desktop shortcuts..."
    TARGET_USER="${SUDO_USER:-$USER}"
    USER_HOME="/home/$TARGET_USER"
    mkdir -p "$USER_HOME/.local/share/applications" "$USER_HOME/Desktop"

    create_desktop() {
        local name="$1" exec_cmd="$2" filename="$3" icon="$4"
        local f="$USER_HOME/.local/share/applications/${filename}.desktop"
        cat > "$f" << DESKEOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${name}
Exec="${exec_cmd}"
Icon=${icon}
Terminal=true
Categories=Development;Security;
Path=${ABS_DIST}
DESKEOF
        chmod 644 "$f"
        cp "$f" "$USER_HOME/Desktop/${filename}.desktop" 2>/dev/null || true
        chmod 644 "$USER_HOME/Desktop/${filename}.desktop" 2>/dev/null || true
        chown "$TARGET_USER:$TARGET_USER" "$f" 2>/dev/null || true
        chown "$TARGET_USER:$TARGET_USER" "$USER_HOME/Desktop/${filename}.desktop" 2>/dev/null || true
    }

    if [ "$BUILD_PY" -eq 1 ]; then create_desktop "🔐 Secure Python v8.0" "$ABS_DIST/python/run_python.sh" "secure_python_v80" "utilities-terminal"; fi
    if [ "$BUILD_JAVA" -eq 1 ]; then create_desktop "🔐 Secure Java v8.0" "$ABS_DIST/java/run_java.sh" "secure_java_v80" "utilities-terminal"; fi
    if [ "$BUILD_RUST" -eq 1 ]; then create_desktop "🔐 Secure Rust v8.0" "$ABS_DIST/rust/secure_rust_app" "secure_rust_v80" "utilities-terminal"; fi
    if command -v code &>/dev/null; then create_desktop "📝 VS Code" "code --no-sandbox" "vscode" "code"; fi
    if command -v update-desktop-database &>/dev/null; then update-desktop-database "$USER_HOME/.local/share/applications/" 2>/dev/null || true; fi
fi

# ---------------------------- Final Summary ----------------------------
header "✅ ULTIMATE v${VERSION} BUILD COMPLETE – Full Edition"
echo -e "${GREEN}Build ID: ${BUILD_ID}${NC}"
echo -e "${GREEN}Output directory: ${ABS_DIST}${NC}"
if [ "$BUILD_PY" -eq 1 ]; then echo -e "  ${CYAN}Python: ${ABS_DIST}/python/run_python.sh${NC}"; fi
if [ "$BUILD_JAVA" -eq 1 ]; then echo -e "  ${CYAN}Java:   ${ABS_DIST}/java/run_java.sh${NC}"; fi
if [ "$BUILD_RUST" -eq 1 ]; then echo -e "  ${CYAN}Rust:   ${ABS_DIST}/rust/secure_rust_app${NC}"; fi
echo -e "\n${YELLOW}Mode: $MODE | Security: $SECURITY_LEVEL | Smoothing: $SMOOTHING_FACTOR${NC}"
echo -e "${YELLOW}License key (save): $LICENSE_KEY${NC}"
echo -e "${YELLOW}HW Salt file: ${SALT_FILE}${NC}"
echo -e "\n${BLUE}Debugging: use --debug flag.${NC}"
echo -e "${BLUE}Quiet mode: use --quiet.${NC}"

if command -v flock &>/dev/null; then
    flock -u 200 2>/dev/null || true
fi
rm -f "$LOCK_FILE" 2>/dev/null || true
