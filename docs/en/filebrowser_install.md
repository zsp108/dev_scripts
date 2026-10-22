# filebrowser_install.sh Usage Guide

## Overview
This is an automated deployment and multi-user isolation management script for FileBrowser Web File Manager across Ubuntu, Debian, CentOS, and RHEL:
1. **Smart Host Detection & Cross-Service Reuse**:
   - Automatically detects private IPs and Cloud ECS public IPs;
   - **Seamless Samba Integration**: If a custom IP or domain was already configured via `samba_install.sh`, FileBrowser automatically detects and defaults to it without manual re-entry!
2. **Command Execution Enabled (`--disableExec=false`)**:
   - Web command execution and script runner capabilities are fully enabled by default.
3. **Multi-User Scope Isolation**: Allows assigning dedicated root directories (scopes) for individual users, while admin has full global view.
4. **Service Management**: Automatically registers and manages systemd or SysVinit background daemon.

---

## Usage Examples

### 1. Interactive Menu (Recommended)
Run the script to open the management panel:
```bash
sudo ./scripts/filebrowser_install.sh
```

### 2. CLI Fast Installation with Custom Host
```bash
# Syntax: sudo ./scripts/filebrowser_install.sh install [root_dir] [port] [admin_pass] [db_path] [--host <ip/domain>]
sudo ./scripts/filebrowser_install.sh install /personal/samba 50002 "Admin@123456" /personal/filebrowser/filebrowser.db --host rmlb1495562.bohrium.tech
```

### System User and File Permissions

Use `--run-user` to select an existing Linux user. The optional `--run-group` defaults to that user's primary group:

```bash
sudo ./scripts/filebrowser_install.sh install /data/downloads 8080 'your-admin-password' /data/filebrowser/filebrowser.db --run-user spz
```

The default is the saved user, then the sudo caller, or root when invoked directly as root. Interactive installation also prompts for the runtime user. This system account is independent of the web login account.

The selection is saved in `/etc/filebrowser/filebrowser.env` and reused for service registration, restarts and reinstalls. systemd, SysVinit and background startup use the selected user/group with umask `0022`. FileBrowser creates directories with `0755` and new/uploaded files with `0644`. Its database and runtime log are owned by the selected user with mode `0640`.

Installation changes ownership and permissions of the data root itself, replacing the previous recursive `777` operation. Existing private data is preserved. Old directories and files copied by other tools may need separate permission changes. Parent directories of the data root and database must permit the runtime user to traverse them; paths served by Nginx must also permit `www-data` to traverse their parents.

### 3. User Management & Scope Isolation
```bash
# Add an isolated user
sudo ./scripts/filebrowser_install.sh adduser alice AlicePass123 /personal/samba/alice

# List all users
sudo ./scripts/filebrowser_install.sh lsusers

# Change password
sudo ./scripts/filebrowser_install.sh setpasswd alice NewPass456

# Delete user
sudo ./scripts/filebrowser_install.sh deluser alice
```
