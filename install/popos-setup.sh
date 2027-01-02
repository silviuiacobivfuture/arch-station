#!/usr/bin/env bash
# popos-setup.sh: the gaming machine. Run once on a fresh Pop!_OS install (the "Gaming machine"
# entries of the stick's boot menu), as your user, with the stick plugged in:
#
#   bash /media/$USER/ARCHSTATION/gaming
#
# Installs the game launchers and tools; the graphics driver comes with the Pop!_OS ISO
# (pick the NVIDIA entry on a machine with an NVIDIA card). NOT tested on hardware yet.
set -euo pipefail
[ "$(id -u)" -ne 0 ] || { echo "run as your user (sudo is used where needed)"; exit 1; }
grep -qi 'pop' /etc/os-release || { echo "this is meant for Pop!_OS"; exit 1; }

echo "==> system update"
sudo apt-get update && sudo apt-get -y full-upgrade
echo "==> Steam, Lutris, GameMode, MangoHud"
sudo dpkg --add-architecture i386 && sudo apt-get update
sudo apt-get install -y steam lutris gamemode mangohud
echo "==> Flatpak apps: Heroic (Epic/GOG), ProtonUp-Qt (Proton-GE), Moonlight, Discord"
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
for app in com.heroicgameslauncher.hgl net.davidotek.pupgui2 com.moonlight_stream.Moonlight com.discordapp.Discord; do
  flatpak install --user -y --noninteractive flathub "$app" || echo "!!  $app not installed"
done
sudo usermod -aG gamemode "$USER" 2>/dev/null || true
echo "==> Done. Reboot, then start Steam once and turn on Steam Play (Proton) for all titles."
