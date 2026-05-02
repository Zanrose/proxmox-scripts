#!/bin/bash
# =============================================================================
# Proxmox Guest Setup Script
# Ubuntu 22.04 / 24.04 LTS
# Installs: QEMU Guest Agent, SPICE Agent, Serial Console (xterm.js)
# =============================================================================

set -euo pipefail

# --- Colours -----------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log()    { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()   { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()  { echo -e "${RED}[ERROR]${NC} $*" >&2; }
header() { echo -e "\n${CYAN}=== $* ===${NC}"; }

# --- Root check --------------------------------------------------------------
if [[ $EUID -ne 0 ]]; then
    error "This script must be run as root (sudo)."
    exit 1
fi

# =============================================================================
# 1. QEMU Guest Agent
#    Required for: IP address reporting in Proxmox UI, live snapshots,
#    graceful shutdown/reboot from Proxmox, freeze/thaw filesystem on backup
# =============================================================================
header "QEMU Guest Agent"

apt-get update -qq

if dpkg -l | grep -q qemu-guest-agent; then
    log "qemu-guest-agent is already installed."
else
    log "Installing qemu-guest-agent..."
    apt-get install -y qemu-guest-agent
fi

log "Enabling and starting qemu-guest-agent service..."
systemctl enable --now qemu-guest-agent
systemctl is-active --quiet qemu-guest-agent \
    && log "qemu-guest-agent is running." \
    || warn "qemu-guest-agent failed to start — ensure the agent is enabled in the VM Options tab in Proxmox."

# =============================================================================
# 2. SPICE Agent (spice-vdagent)
#    Required for: clipboard sharing, dynamic guest resolution, drag-and-drop
#    NOTE: VM must have Display set to SPICE in Proxmox hardware config.
#          Add a SPICE channel device (spicevmc) if not already present.
# =============================================================================
header "SPICE Agent"

if dpkg -l | grep -q spice-vdagent; then
    log "spice-vdagent is already installed."
else
    log "Installing spice-vdagent..."
    apt-get install -y spice-vdagent
fi

log "Enabling spice-vdagent service..."
# spice-vdagent is session-based (runs per user login), but the socket daemon
# runs as a system service.
systemctl enable spice-vdagentd 2>/dev/null || true
systemctl start  spice-vdagentd 2>/dev/null \
    && log "spice-vdagentd is running." \
    || warn "spice-vdagentd could not start — this is expected if no SPICE display device is attached."

# =============================================================================
# 3. Serial Console for xterm.js
#    xterm.js in Proxmox connects to the VM's serial port (ttyS0).
#    This configures systemd to spawn a getty on ttyS0.
#    NOTE: VM must have a Serial Port (serial0) added in Proxmox hardware.
# =============================================================================
header "Serial Console (xterm.js)"

log "Enabling getty on ttyS0 (serial console)..."
systemctl enable serial-getty@ttyS0.service
systemctl start  serial-getty@ttyS0.service
systemctl is-active --quiet serial-getty@ttyS0.service \
    && log "Serial console (ttyS0) is active." \
    || warn "serial-getty@ttyS0 failed to start — ensure a Serial Port (serial0) is added in the VM hardware config."

# Optional: also enable on ttyS1 if you have a second serial port
# systemctl enable serial-getty@ttyS1.service
# systemctl start  serial-getty@ttyS1.service

# =============================================================================
# 4. GRUB: Add serial console output (optional but recommended for xterm.js)
#    Makes boot output visible in the xterm.js console.
# =============================================================================
header "GRUB Serial Console Output"

GRUB_FILE="/etc/default/grub"
GRUB_BACKUP="/etc/default/grub.bak.$(date +%Y%m%d%H%M%S)"

log "Backing up GRUB config to ${GRUB_BACKUP}..."
cp "$GRUB_FILE" "$GRUB_BACKUP"

# Check if serial console params are already present
if grep -q "console=ttyS0" "$GRUB_FILE"; then
    log "GRUB serial console parameters already set — skipping."
else
    log "Patching GRUB_CMDLINE_LINUX for serial console..."
    # Append console=tty0 console=ttyS0,115200n8 so output goes to both
    # the graphical console (noVNC/SPICE) AND the serial console (xterm.js)
    sed -i 's/^GRUB_CMDLINE_LINUX="\(.*\)"/GRUB_CMDLINE_LINUX="\1 console=tty0 console=ttyS0,115200n8"/' "$GRUB_FILE"

    log "Updating GRUB..."
    update-grub
    log "GRUB updated. Changes take effect on next reboot."
fi

# =============================================================================
# Summary
# =============================================================================
header "Setup Complete"

echo ""
echo -e "  ${GREEN}✓${NC} QEMU Guest Agent   — qemu-guest-agent"
echo -e "  ${GREEN}✓${NC} SPICE Agent        — spice-vdagent / spice-vdagentd"
echo -e "  ${GREEN}✓${NC} Serial Console     — serial-getty@ttyS0"
echo -e "  ${GREEN}✓${NC} GRUB patched       — console=tty0 console=ttyS0,115200n8"
echo ""
echo -e "${YELLOW}Proxmox-side requirements (check these in your VM config):${NC}"
echo "  • QEMU Guest Agent:  VM Options → QEMU Guest Agent → Enabled"
echo "  • SPICE console:     Hardware → Display → SPICE (+ add Spicevmc channel)"
echo "  • xterm.js console:  Hardware → Add → Serial Port → serial0"
echo ""
warn "A reboot is recommended to apply GRUB changes and ensure all services start cleanly."
echo ""
