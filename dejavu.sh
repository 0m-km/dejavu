#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROGS_FILE="${1:-$SCRIPT_DIR/static/progs.csv}"
SRC_DIR="$HOME/.config/build"
DOTFILES_REPO="https://github.com/0m-km/dotfiles"
DOTFILES_BRANCH="fedora"
BETTERFOX_REPO="https://github.com/yokoffing/Betterfox"
WALLPAPER_URL="https://raw.githubusercontent.com/dracula/wallpaper/master/first-collection/fedora.png"
LF_URL="https://github.com/gokcehan/lf/releases/latest/download/lf-linux-amd64.tar.gz"
NERD_FONT_URL="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz"
CLAUDE_INSTALL_URL="https://claude.ai/install.sh"
failed=()

check_not_root() {
  if [[ $EUID -eq 0 ]]; then
    printf 'Run this script as your normal user, not root; it uses sudo when needed.\n' >&2
    exit 1
  fi
}

keep_sudo_alive() {
  sudo -v
  while true; do
    sudo -n true
    sleep 60
    kill -0 "$$" 2>/dev/null || exit
  done &
  SUDO_KEEPALIVE_PID=$!
  trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT
}

configure_dnf() {
  # setopt rewrites the keys in /etc/dnf/dnf.conf, so reruns don't duplicate them.
  sudo dnf config-manager setopt max_parallel_downloads=10 defaultyes=True
}

install_prerequisites() {
  sudo dnf upgrade -y --refresh
  sudo dnf install -y git
}

setup_repos() {
  local repo

  # Brave and VS Code ship their own repos; dnf -y imports their keys on first install.
  for repo in "$SCRIPT_DIR"/static/repos/*.repo; do
    sudo install -Dm644 "$repo" "/etc/yum.repos.d/$(basename "$repo")"
  done
}

clone_or_pull() {
  local repository="$1"
  local project_dir="$2"
  local branch="${3:-}"

  if [[ -d "$project_dir/.git" ]]; then
    git -C "$project_dir" pull --ff-only
  elif [[ -e "$project_dir" ]]; then
    printf 'Cannot clone %s: %s exists but is not a Git repository.\n' "$repository" "$project_dir" >&2
    return 1
  else
    git clone ${branch:+--branch "$branch"} "$repository" "$project_dir"
  fi
}

main_install() {
  sudo dnf install -y "$1"
}

git_make_install() {
  local repository="$1"
  local project_dir="$SRC_DIR/$(basename "$repository" .git)"

  # set -e is off inside a function called with ||, so stop on each failure.
  clone_or_pull "$repository" "$project_dir" || return 1
  make -C "$project_dir" || return 1
  sudo make -C "$project_dir" install
}

installation_loop() {
  local rows
  local row
  local tag
  local program
  local purpose
  local n=0

  if [[ ! -f "$PROGS_FILE" ]]; then
    printf 'Package list not found: %s\n' "$PROGS_FILE" >&2
    exit 1
  fi

  mkdir -p "$SRC_DIR"
  mapfile -t rows < <(grep -v -e '^#' -e '^[[:space:]]*$' "$PROGS_FILE")

  for row in "${rows[@]}"; do
    IFS=, read -r tag program purpose <<<"$row"
    purpose="${purpose#\"}"
    purpose="${purpose%\"}"
    n=$((n + 1))
    printf '\n[%d/%d] %s %s\n' "$n" "${#rows[@]}" "$program" "$purpose"

    case "$tag" in
      G) git_make_install "$program" || failed+=("$program") ;;
      *) main_install "$program" || failed+=("$program") ;;
    esac
  done
}

install_extras() {
  install_lf || failed+=("lf")
  install_nerd_font || failed+=("JetBrainsMono Nerd Font")
  install_claude_code || failed+=("claude-code")
}

install_lf() {
  # lf isn't packaged for Fedora; its release is a single static binary.
  [[ -x "$HOME/.local/bin/lf" ]] && return
  mkdir -p "$HOME/.local/bin"
  curl -fsSL "$LF_URL" | tar -xz -C "$HOME/.local/bin" lf
}

install_nerd_font() {
  local font_dir="$HOME/.local/share/fonts/JetBrainsMonoNerd"
  local download_dir

  [[ -d "$font_dir" ]] && return
  download_dir="$(mktemp -d)"
  curl -fsSL "$NERD_FONT_URL" | tar -xJ -C "$download_dir" || return 1
  mkdir -p -- "$(dirname -- "$font_dir")"
  mv -- "$download_dir" "$font_dir"
  fc-cache -f "$font_dir"
}

install_claude_code() {
  [[ -x "$HOME/.local/bin/claude" ]] && return
  curl -fsSL "$CLAUDE_INSTALL_URL" | bash
}

link_file() {
  local source="$1"
  local target="$2"

  if [[ -L "$target" && "$(readlink -- "$target")" == "$source" ]]; then
    return
  fi
  if [[ -e "$target" || -L "$target" ]]; then
    mv -- "$target" "$target.bak"
    printf 'Backed up %s to %s.bak\n' "$target" "$target"
  fi

  mkdir -p -- "$(dirname -- "$target")"
  ln -s -- "$source" "$target"
}

deploy_dotfiles() {
  local dotfiles_dir="$SRC_DIR/dotfiles"
  local file

  clone_or_pull "$DOTFILES_REPO" "$dotfiles_dir" "$DOTFILES_BRANCH"

  while IFS= read -r -d '' file; do
    [[ $file == README.md || $file == LICENSE ]] && continue
    link_file "$dotfiles_dir/$file" "$HOME/$file"
  done < <(git -C "$dotfiles_dir" ls-files -z)
}

setup_firefox() {
  local firefox_dir="${XDG_CONFIG_HOME:-$HOME/.config}/mozilla/firefox"
  local betterfox_dir="$SRC_DIR/Betterfox"
  local screenshot_dir
  local profile

  # Firefox keeps using ~/.mozilla if it already exists; new installs use XDG.
  if [[ -d "$HOME/.mozilla/firefox" ]]; then
    firefox_dir="$HOME/.mozilla/firefox"
  fi

  if [[ ! -f "$firefox_dir/installs.ini" ]]; then
    # A headless start creates the default-release profile, then exits after the screenshot.
    screenshot_dir="$(mktemp -d)"
    firefox --headless --screenshot "$screenshot_dir/blank.png" about:blank >/dev/null 2>&1 || true
    rm -rf -- "$screenshot_dir"
  fi

  profile="$(sed -n '/^Default=/{s///p;q}' "$firefox_dir/installs.ini" 2>/dev/null || true)"
  if [[ -z $profile ]]; then
    printf 'No default Firefox profile found in %s.\n' "$firefox_dir" >&2
    return 1
  fi
  [[ $profile == /* ]] || profile="$firefox_dir/$profile"

  clone_or_pull "$BETTERFOX_REPO" "$betterfox_dir"
  link_file "$betterfox_dir/user.js" "$profile/user.js"
}

setup_wallpaper() {
  # ~/.config/dwl/autostart shows this file with swaybg.
  local wallpaper="$HOME/.local/share/wallpapers/dracula.png"

  if [[ ! -f "$wallpaper" ]]; then
    curl -fsSL --create-dirs -o "$wallpaper.part" "$WALLPAPER_URL"
    mv -- "$wallpaper.part" "$wallpaper"
  fi
}

setup_gtk_theme() {
  local theme_dir="$HOME/.local/share/themes/Dracula"
  local extract_dir
  local file
  local settings
  local version

  if [[ ! -d "$theme_dir" ]]; then
    extract_dir="$(mktemp -d)"
    unzip -q "$SCRIPT_DIR/static/gtk/dracula-gtk.zip" -d "$extract_dir"
    mkdir -p -- "$(dirname -- "$theme_dir")"
    mv -- "$extract_dir/gtk-master" "$theme_dir"
    rm -rf -- "$extract_dir"
  fi

  # libadwaita apps ignore the theme name and load this CSS, which points at ../assets.
  link_file "$theme_dir/assets" "$HOME/.config/assets"
  for file in gtk.css gtk-dark.css; do
    link_file "$theme_dir/gtk-4.0/$file" "$HOME/.config/gtk-4.0/$file"
  done

  # GTK on Wayland reads the theme from gsettings; settings.ini covers apps that don't.
  for version in 3.0 4.0; do
    settings="$HOME/.config/gtk-$version/settings.ini"
    if [[ -f "$settings" ]]; then
      # shortcut: a file without a gtk-theme-name line stays unthemed, add the line if that ever happens.
      sed -i 's/^gtk-theme-name=.*/gtk-theme-name=Dracula/' "$settings"
    else
      mkdir -p -- "$(dirname -- "$settings")"
      printf '[Settings]\ngtk-theme-name=Dracula\n' >"$settings"
    fi
  done
  gsettings set org.gnome.desktop.interface gtk-theme Dracula
}

setup_firewall() {
  # Fedora Server's default zone allows ssh and cockpit and rejects other incoming traffic.
  sudo systemctl enable --now firewalld.service
}

setup_docker() {
  # Bind published ports to localhost by default; Docker's NAT rules bypass the firewall.
  sudo install -Dm644 "$SCRIPT_DIR/static/docker/daemon.json" /etc/docker/daemon.json
  sudo systemctl enable --now docker.service
  sudo usermod -aG docker "$USER"
}

setup_kvm() {
  local net_info

  # Fedora runs libvirt as one daemon per driver, started by these sockets.
  sudo systemctl enable --now virtqemud.socket virtnetworkd.socket virtstoraged.socket
  sudo usermod -aG libvirt "$USER"

  # libvirt adds its own firewalld zone for virbr0, so no firewall rules are needed.
  sudo virsh net-autostart default
  net_info="$(sudo virsh net-info default)"
  if ! grep -Eq '^Active:[[:space:]]+yes' <<<"$net_info"; then
    sudo virsh net-start default
  fi

  mkdir -p "$HOME/.config/libvirt"
  printf 'uri_default = "qemu:///system"\n' >"$HOME/.config/libvirt/libvirt.conf"
}

setup_oom_protection() {
  # dwl apps share one session cgroup, so systemd-oomd could kill the whole session.
  if systemctl cat systemd-oomd.service >/dev/null 2>&1; then
    sudo systemctl disable --now systemd-oomd.service systemd-oomd.socket
  fi
  sudo install -Dm644 "$SCRIPT_DIR/static/earlyoom/earlyoom" /etc/default/earlyoom
  sudo install -Dm644 "$SCRIPT_DIR/static/zram/zram-generator.conf" /etc/systemd/zram-generator.conf
  sudo systemctl daemon-reload
  sudo systemctl enable earlyoom.service
  sudo systemctl restart earlyoom.service
  # shortcut: start is a no-op if zram0 is already active, so a resize waits for the next reboot.
  sudo systemctl start systemd-zram-setup@zram0.service
}

print_summary() {
  if ((${#failed[@]})); then
    printf '\nThese entries failed to install: %s\n' "${failed[*]}" >&2
  fi
  printf '\nDocker and libvirt group membership was added for %s; log out and back in to use them without sudo.\n' "$USER"
}

main() {
  check_not_root
  keep_sudo_alive
  configure_dnf
  install_prerequisites
  setup_repos
  installation_loop
  install_extras
  deploy_dotfiles
  setup_firefox
  setup_wallpaper
  setup_gtk_theme
  setup_firewall
  setup_docker
  setup_kvm
  setup_oom_protection
  print_summary
}

main "$@"
