# derper_install.sh Usage Guide

## Overview
An automated deployment and operations script for Tailscale Custom DERP Relay and STUN UDP punch servers:
1. **Apple TLS Compliance (365-day validity, SAN & ServerAuth EKU)**:
   - Enforces certificate validity <= 365 days to comply with Apple's strict 398-day limit (macOS 10.15+ / iOS 13+).
   - Injects `subjectAltName` and `serverAuth` extended key usage, preventing `Trust evaluate failure` on Apple devices & Shadowrocket.
2. **STUN UDP Support (Resolves UDP: false)**:
   - Enables STUN UDP port (default 3478 UDP) with automatic firewall configuration.
   - Restores NAT mapping detection in `tailscale netcheck` and enables direct peer-to-peer UDP hole punching.
3. **Service Daemon & Operations**:
   - Registers `/etc/init.d/derper` service and automatically runs `systemctl daemon-reload` on systemd hosts so `service derper` is immediately available, supporting start, stop, restart, status, and live log tailing.
4. **One-Click Certificate Regeneration & Tailscale `derpMap` Output**:
   - Supports `gencert` command to regenerate and hot-reload Apple-compliant certificates on existing servers.
   - Automatically prints a ready-to-paste Tailscale Admin Console `derpMap` snippet after installation (or anytime via the `derpmap` subcommand).

---

## Usage Examples

### 1. Default Quick Installation
```bash
sudo ./scripts/derper_install.sh
# Or via Makefile:
make install-derper
```

### 2. Custom Parameters Installation
```bash
# Syntax: sudo ./scripts/derper_install.sh [domain] [port] [stun_port]
sudo ./scripts/derper_install.sh rmlb1495562.bohrium.tech 50003 3478
```

### 3. Regenerate Apple-Compliant 365-Day Certificate
```bash
sudo ./scripts/derper_install.sh gencert rmlb1495562.bohrium.tech
# Or via Makefile:
make derper-gencert
```

### 4. Service Management & Logs
```bash
# Check status
service derper status

# View live logs
service derper logs

# Restart service
service derper restart
```

### 5. Print Tailscale `derpMap` Configuration
```bash
# Print derpMap JSON for the currently installed node
./scripts/derper_install.sh derpmap

# Or generate for a custom domain/port/STUN port
REGION_ID=901 ./scripts/derper_install.sh derpmap derp.example.com 50003 3478
```

### 6. Uninstall DERP Service
```bash
sudo ./scripts/derper_install.sh uninstall
```
