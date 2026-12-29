# ts_routes.sh / ts-routes.bat Usage Guide

## Overview
Interactive utility for managing Tailscale subnet route advertisements (`--advertise-routes`) on Windows hosts. Includes `ts_routes.sh` for **Git Bash / WSL** and `ts-routes.bat` for **native Windows** (auto-elevates via UAC).

## Features
- **List Advertised Routes**: Reads active subnet routes from `tailscale debug prefs` (excluding default routes `0.0.0.0/0` and `::/0`).
- **Scan VPN Routes (`S`)**: Automatically discovers private CIDR routes on VPN interfaces and lets you advertise selected or `all` routes.
- **Inspect IP Route (`C`)**: Checks which interface, prefix, and next hop an IP matches, detects proxy TUN hijacking or default-route fallback, and offers one-step advertisement.
- **Manual Add (`A`)**: Accepts comma- or space-separated CIDRs/IPs (automatically appends `/32` to bare IPs).
- **Delete by Index (`D`)**: Removes an advertised route by its list number.

## Usage

### 1. Git Bash / WSL
```bash
./scripts/tools/ts_routes.sh
```

### 2. Native Windows
Double-click or run `scripts/tools/ts-routes.bat` from Command Prompt (the script automatically requests Administrator privileges).

> **Note**: After adding new subnet routes, approve them in the Tailscale Admin Console.
