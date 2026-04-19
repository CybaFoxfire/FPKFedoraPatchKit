#!/bin/bash
# CybaPatcher Updater - Enterprise Fedora Update & Source Management
# Features: flatpak, snap, dnf, source verification, helper flatpak installation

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

LOG_FILE="/tmp/cybapatcher_updater_$(date +%Y%m%d_%H%M%S).log"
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
            delay=$((delay * 2))
            ((attempt++))
        fi
    done
}

# ------------------------------
# Prerequisite checks
# ------------------------------
check_internet() {
    log_step "Checking internet connectivity..."
    if ! ping -c 1 -W 2 8.8.8.8 &>/dev/null; then
        log_error "No internet connection. Please connect and retry."
        exit 1
    fi
    log_success "Internet reachable."
}

# ------------------------------
# Core update functions
# ------------------------------
update_dnf() {
    log_step "Running DNF upgrade..."
    watchdog_retry "sudo dnf upgrade -y"
    log_success "DNF upgrade completed."
}

update_flatpak() {
    log_step "Running Flatpak update..."
    if ! command -v flatpak &>/dev/null; then
        log_warn "Flatpak not installed. Skipping."
        return 0
    fi
    watchdog_retry "flatpak update -y"
    log_success "Flatpak update completed."
}

update_snap() {
    log_step "Running Snap refresh..."
    if ! command -v snap &>/dev/null; then
        log_warn "Snap not installed. Skipping."
        return 0
    fi
    watchdog_retry "sudo snap refresh"
    log_success "Snap refresh completed."
}

update_all() {
    log_step "========== CybaPatcher FULL UPDATE =========="
    update_dnf
    update_flatpak
    update_snap
    log_success "All updates finished."
    recommend_sources
    install_helper_flatpaks
}

# ------------------------------
# Source recommendation section (non‑intrusive)
# ------------------------------
recommend_sources() {
    log_step "Checking software sources (recommendations only)..."

    echo -e "${CYAN}--- Discover / Software Center Settings ---${RESET}"
    echo -e "${YELLOW}Please ensure the following sources are enabled in Discover → Settings:${RESET}"
    echo "  • FlatHub (upper right corner)"
    echo "  • Snap Packages (bottom right corner)"
    echo ""

    echo -e "${CYAN}--- Flatpak remotes (should include) ---${RESET}"
    if flatpak remotes --columns=name,url 2>/dev/null | grep -qi "flathub"; then
        log_success "Flathub already present."
    else
        log_warn "Flathub missing. Enable via: flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo"
    fi
    if flatpak remotes 2>/dev/null | grep -qi "fedora"; then
        log_success "Fedora Flatpaks already present."
    else
        log_warn "Fedora Flatpaks missing. Consider enabling: registry.fedoraproject.org"
    fi

    echo -e "${CYAN}--- Firmware sources (fwupd) ---${RESET}"
    if command -v fwupdmgr &>/dev/null; then
        if fwupdmgr get-remotes 2>/dev/null | grep -qi "lvfs"; then
            log_success "LVFS (Linux Vendor Firmware Service) enabled."
        else
            log_warn "LVFS not enabled. Run: fwupdmgr enable-remote lvfs"
        fi
        if fwupdmgr get-remotes 2>/dev/null | grep -qi "vendor"; then
            log_success "Vendor directory firmware source enabled."
        else
            log_warn "Vendor firmware source missing. Run: fwupdmgr enable-remote vendor-directory"
        fi
    else
        log_warn "fwupd not installed – firmware updates unavailable."
    fi

    echo -e "${CYAN}--- DNF repositories (should include) ---${RESET}"
    declare -A repos=(
        ["fedora"]="Fedora Base"
        ["updates"]="Fedora Updates"
        ["fedora-cisco-openh264"]="Fedora OpenH264 (Cisco)"
        ["rpmfusion-free"]="RPM Fusion Free"
        ["rpmfusion-free-updates"]="RPM Fusion Free Updates"
        ["rpmfusion-nonfree"]="RPM Fusion Nonfree"
        ["rpmfusion-nonfree-updates"]="RPM Fusion Nonfree Updates"
    )
    for repo in "${!repos[@]}"; do
        if dnf repolist --enabled 2>/dev/null | grep -qw "^$repo"; then
            log_success "${repos[$repo]} ($repo) enabled."
        else
            if [[ $repo == rpmfusion* ]]; then
                log_warn "${repos[$repo]} ($repo) missing. Install RPM Fusion free/nonfree first."
            else
                log_warn "${repos[$repo]} ($repo) missing. Enable via: sudo dnf config-manager --set-enabled $repo"
            fi
        fi
    done

    echo -e "${CYAN}--- RPM Fusion - Nonfree subsections (NVIDIA & Steam) ---${RESET}"
    if dnf repolist 2>/dev/null | grep -qi "rpmfusion-nonfree-nvidia"; then
        log_success "RPM Fusion Nonfree NVIDIA present."
    else
        log_warn "NVIDIA driver repo not found – install rpmfusion-nonfree-release-tainted"
    fi
    if dnf repolist 2>/dev/null | grep -qi "rpmfusion-nonfree-steam"; then
        log_success "RPM Fusion Nonfree Steam present."
    else
        log_warn "Steam repo not found – install rpmfusion-nonfree-steam"
    fi

    log_info "If any sources are missing, enable them via Discover GUI or the commands shown above."
    log_info "Packages may only appear after an update – re-run this script later."
}

# ------------------------------
# Helper flatpaks (silent install)
# ------------------------------
install_helper_flatpaks() {
    log_step "Ensuring essential Flatpaks are present (Flatseal, Gear Lever)..."
    if ! command -v flatpak &>/dev/null; then
        log_warn "Flatpak not installed – cannot install helper applications."
        return 0
    fi

    # Flatseal
    if flatpak list --columns=application | grep -qi "com.github.tchx84.Flatseal"; then
        log_success "Flatseal already installed."
    else
        log_info "Installing Flatseal..."
        watchdog_retry "flatpak install -y flathub com.github.tchx84.Flatseal"
        log_success "Flatseal installed."
    fi

    # Gear Lever
    if flatpak list --columns=application | grep -qi "it.mijorus.gearlever"; then
        log_success "Gear Lever already installed."
    else
        log_info "Installing Gear Lever..."
        watchdog_retry "flatpak install -y flathub it.mijorus.gearlever"
        log_success "Gear Lever installed."
    fi
}

# ------------------------------
# Interactive Menu
# ------------------------------
show_menu() {
    clear
    echo -e "${CYAN}============================================${RESET}"
    echo -e "${CYAN}   CybaPatcher Updater - Enterprise Edition${RESET}"
    echo -e "${CYAN}============================================${RESET}"
    echo -e "${GREEN}1)${RESET} Update ALL (DNF + Flatpak + Snap) [RECOMMENDED]"
    echo -e "${GREEN}2)${RESET} DNF upgrade only"
    echo -e "${GREEN}3)${RESET} Flatpak update only"
    echo -e "${GREEN}4)${RESET} Snap refresh only"
    echo -e "${GREEN}5)${RESET} Check & recommend missing sources"
    echo -e "${GREEN}6)${RESET} Install Flatseal & Gear Lever (if missing)"
    echo -e "${RED}7)${RESET} Exit"
    echo -e "${CYAN}============================================${RESET}"
    read -rp "Choose option [1-7]: " choice
    case $choice in
        1) update_all ;;
        2) update_dnf ;;
        3) update_flatpak ;;
        4) update_snap ;;
        5) recommend_sources ;;
        6) install_helper_flatpaks ;;
        7) log_info "Exiting. Log saved to $LOG_FILE"; exit 0 ;;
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
check_internet
show_menu
