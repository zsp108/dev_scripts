# samba_install.sh Usage Guide

## Overview
A comprehensive automated deployment and operations script for Samba multi-user isolated file servers across Ubuntu, Debian, CentOS, RHEL, OpenWrt, Arch, and Alpine Linux:
1. **Multi-User Storage Isolation**: Default directory `/personal/samba/<username>`, ensuring strict separation.
2. **All-Interface Binding & Tailscale / VPN Support**:
   - Automatically sets `bind interfaces only = no`, allowing Samba to listen on all interfaces including Tailscale (`tailscale0`), WireGuard, and physical adapters.
   - Includes one-click automatic fixing for OpenWrt `/etc/samba/smb.conf.template` and Linux configs.
3. **Smart Storage Adaptation**:
   - **Local Fast Disks (ext4/xfs/btrfs)**: Uses **Native xattr Stream Template**.
   - **NFS / Cloud NAS / Virtual Shares**: Automatically switches to **Netatalk Compatible Template**, eliminating macOS 100093 errors.
4. **Custom Port Support**: Allows configuring custom ports (e.g., 50001) to bypass ISP 445 blocks.
5. **Cloud ECS & Public IP / Domain Support**: Automatically detects private and public IPs with cross-service reuse.
6. **macOS Bonjour (mDNS) Broadcast**: Enables Avahi auto-discovery in macOS Finder.

---

## Usage Examples

### 1. Interactive Menu (Recommended)
Run the script to open the management panel:
```bash
sudo ./scripts/samba_install.sh
```

### 2. Enable All-Interface Binding / Tailscale Support (bind interfaces only = no)
```bash
sudo ./scripts/samba_install.sh bind-all
# Or via Makefile:
make samba-bind-all
```

### 3. User & Port Management
```bash
# Add a private user disk
sudo ./scripts/samba_install.sh adduser alice AlicePassword

# Change user password
sudo ./scripts/samba_install.sh passwd alice NewPassword

# List configured users
sudo ./scripts/samba_install.sh lsusers

# Change listening port
sudo ./scripts/samba_install.sh setport 50001

# View cross-platform connection guide
sudo ./scripts/samba_install.sh guide spz
```
