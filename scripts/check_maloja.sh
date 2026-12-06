#!/usr/bin/env bash
set -u

# Check if Maloja is installed or running on a target server
TARGET="${1:-nbz@192.168.4.52}"

echo "======================================================"
echo " Checking Maloja Status on: $TARGET"
echo "======================================================"

ssh "$TARGET" '
echo "=== 1. Binary / Executable in PATH ==="
which maloja 2>/dev/null || echo "Not found in PATH"

echo ""
echo "=== 2. Listening Port (Default 42010) ==="
ss -tulpn 2>/dev/null | grep 42010 || echo "Port 42010 is not listening"

echo ""
echo "=== 3. Running Processes ==="
ps aux | grep -i "[m]aloja" || echo "No maloja processes running"

echo ""
echo "=== 4. Docker / Podman Containers ==="
docker ps -a 2>/dev/null | grep -i maloja || podman ps -a 2>/dev/null | grep -i maloja || echo "No container found"
docker images 2>/dev/null | grep -i maloja || echo "No docker image found"

echo ""
echo "=== 5. Python Packages ==="
python3 -m pip list 2>/dev/null | grep -i maloja || echo "Not in global pip"

echo ""
echo "=== 6. Services (OpenRC / systemd) ==="
ls -la /etc/init.d/*maloja* 2>/dev/null || ls -la /etc/systemd/system/*maloja* 2>/dev/null || echo "No service file registered"

echo ""
echo "=== 7. Config & Data Directories ==="
ls -ld /etc/maloja ~/.config/maloja ~/.local/share/maloja /var/lib/maloja 2>/dev/null || echo "No standard maloja directories found"
'
