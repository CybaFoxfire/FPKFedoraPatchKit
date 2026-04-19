#!/bin/bash
# CybaPatcher Enterprise - Fedora VLC & H.264 Automation
# Features: watchdog retries, colorized logging, timestamping, idempotent operations

set -eo pipefail

# ------------------------------
# Color & logging configuration
# ------------------------------
readonly RESET='\033[0m'
readonly BLUE='\033[0;34m'
readonly YELLOW='\033[0;33m'
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly CYAN='\033[0;36m'

# Log file
LOG_FILE="/tmp/cybapatcher_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

timestamp() { date +"%Y-%m-%d %H:%M:%S"; }

log_info()    { echo -e "${BLUE}[INFO]$(timestamp)${RESET} $*"; }
log_warn()    { echo -e "${YELLOW}[WARNING]$(timestamp)${RESET} $*"; }
log_error()   { echo -e "${RED}[ERROR]$(timestamp)${RESET} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]$(timestamp)${RESET} $*"; }
log_step()    { echo -e "${CYAN}[STEP]$(timestamp)${RESET} $*"; }

# ------------------------------
# Watchdog / Retry Engine
# ------------------------------
watchdog_retry() {
    local max_attempts=3
    local delay=5
    local attempt=1
    local cmd="$*"

    while [[ $attempt -le $max_attempts ]]; do
        log_info "Executing (attempt $attempt/$max_attempts): $cmd"
        if eval "$cmd"; then
            log_success "Command succeeded: $cmd"
            return 0
        else
            log_warn "Command failed (exit $?): $cmd"
            if [[ $attempt -eq $max_attempts ]]; then
                log_error "Max attempts reached. Giving up."
                return 1
            fi
            sleep $delay
            delay=$((delay * 2))  # exponential backoff
            ((attempt++))
        fi
    done
}

# ------------------------------
# Prerequisite checks
# ------------------------------
check_root_or_sudo() {
    if [[ $EUID -ne 0 ]]; then
        log_warn "This script uses sudo. You will be prompted for your password."
    fi
}

check_internet() {
    log_step "Checking internet connectivity..."
    if ! ping -c 1 -W 2 8.8.8.8 &>/dev/null; then
        log_error "No internet connection. Please connect and retry."
        exit 1
    fi
    log_success "Internet reachable."
}

check_fedora() {
    if ! grep -qi "fedora" /etc/os-release; then
        log_warn "This script is designed for Fedora. Continuing may fail."
    else
        local fedora_ver=$(rpm -E %fedora)
        log_info "Detected Fedora $fedora_ver"
    fi
}

# ------------------------------
# Core functions (idempotent, with watchdog)
# ------------------------------
enable_rpmfusion() {
    log_step "Enabling RPM Fusion (free & non-free)..."
    local releasever=$(rpm -E %fedora)
    local free_url="https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-${releasever}.noarch.rpm"
    local nonfree_url="https://download1.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${releasever}.noarch.rpm"

    if dnf repolist 2>/dev/null | grep -q "rpmfusion-free"; then
        log_info "RPM Fusion already enabled."
        return 0
    fi

    watchdog_retry "sudo dnf install -y $free_url $nonfree_url"
    log_success "RPM Fusion repositories installed."
}

swap_mesa() {
    log_step "Swapping Mesa drivers for freeworld (hardware video decoding)..."
    if dnf list installed mesa-va-drivers &>/dev/null; then
        watchdog_retry "sudo dnf swap -y mesa-va-drivers mesa-va-drivers-freeworld"
    else
        watchdog_retry "sudo dnf install -y mesa-va-drivers-freeworld"
    fi

    if dnf list installed mesa-vdpau-drivers &>/dev/null; then
        watchdog_retry "sudo dnf swap -y mesa-vdpau-drivers mesa-vdpau-drivers-freeworld"
    else
        watchdog_retry "sudo dnf install -y mesa-vdpau-drivers-freeworld"
    fi
    log_success "Mesa freeworld drivers active."
}

install_intel_media_driver() {
    log_step "Installing intel-media-driver for iGPU (i5-3470)..."
    watchdog_retry "sudo dnf install -y intel-media-driver"
    log_success "Intel media driver installed."
}

swap_ffmpeg() {
    log_step "Replacing ffmpeg-free with full ffmpeg..."
    if dnf list installed ffmpeg-free &>/dev/null; then
        watchdog_retry "sudo dnf swap -y ffmpeg-free ffmpeg --allowerasing"
    else
        watchdog_retry "sudo dnf install -y ffmpeg"
    fi
    log_success "Full ffmpeg installed."
}

install_vlc() {
    log_step "Installing VLC media player..."
    watchdog_retry "sudo dnf install -y vlc"
    log_success "VLC installed."
}

install_shuffle_lua() {
    log_step "Installing VLC Shuffle Playlist Lua extension..."
    local lua_dir="$HOME/.local/share/vlc/lua/extensions"
    mkdir -p "$lua_dir"
    local script_url="https://raw.githubusercontent.com/Courage-1984/VLC-Shuffle-Playlist-WORKING/main/shuffle.lua"
    watchdog_retry "curl -Lo '$lua_dir/shuffle.lua' '$script_url'"
    log_success "Shuffle script placed in $lua_dir"
    log_info "Restart VLC → View → Shuffle Playlist"
}

install_all() {
    log_step "========== CybaPatcher FULL INSTALL =========="
    enable_rpmfusion
    swap_mesa
    install_intel_media_driver
    swap_ffmpeg
    install_vlc
    install_shuffle_lua
    log_success "All components installed."
    log_warn "A reboot is strongly recommended for video driver changes to take effect."
}

# ------------------------------
# Interactive Menu (colorized)
# ------------------------------
show_menu() {
    clear
    echo -e "${CYAN}========================================${RESET}"
    echo -e "${CYAN}   CybaPatcher Enterprise - VLC & H.264${RESET}"
    echo -e "${CYAN}========================================${RESET}"
    echo -e "${GREEN}1)${RESET} Install ALL (recommended)"
    echo -e "${GREEN}2)${RESET} Enable RPM Fusion only"
    echo -e "${GREEN}3)${RESET} Swap Mesa drivers (freeworld)"
    echo -e "${GREEN}4)${RESET} Install Intel Media Driver"
    echo -e "${GREEN}5)${RESET} Swap ffmpeg-free → full ffmpeg"
    echo -e "${GREEN}6)${RESET} Install VLC"
    echo -e "${GREEN}7)${RESET} Install Shuffle Playlist Lua script"
    echo -e "${RED}8)${RESET} Exit"
    echo -e "${CYAN}========================================${RESET}"
    read -rp "Choose option [1-8]: " choice
    case $choice in
        1) install_all ;;
        2) enable_rpmfusion ;;
        3) swap_mesa ;;
        4) install_intel_media_driver ;;
        5) swap_ffmpeg ;;
        6) install_vlc ;;
        7) install_shuffle_lua ;;
        8) log_info "Exiting. Log saved to $LOG_FILE"; exit 0 ;;
        *) log_warn "Invalid option"; sleep 1; show_menu ;;
    esac
    echo ""
    read -rp "Press Enter to return to menu..."
    show_menu
}

# ------------------------------
# Main
# ------------------------------
trap 'log_error "Script interrupted (Ctrl+C). Log: $LOG_FILE"; exit 130' INT
check_root_or_sudo
check_internet
check_fedora
show_menu
