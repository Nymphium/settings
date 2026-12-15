#!/usr/bin/env zsh

# ==============================================================================
# Setup Script for Dotfiles
# ==============================================================================
# Refactored for readability, error handling, modularity, and idempotency.
# ==============================================================================

set -euo pipefail

# ------------------------------------------------------------------------------
# Constants & Configuration
# ------------------------------------------------------------------------------

readonly REPO_ROOT="${0:a:h}"
readonly SETTING_FILES="${REPO_ROOT}/settingfiles"
readonly TARGET_DIR="${HOME}"
readonly XDG_CONFIG_HOME="${TARGET_DIR}/.config"
readonly BIN_DIR="${TARGET_DIR}/bin"

# Colors for logging
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m' # No Color

# ------------------------------------------------------------------------------
# Helper Functions
# ------------------------------------------------------------------------------

log_info() {
  printf "${BLUE}[INFO]${NC} %s\n" "$1"
}

log_success() {
  printf "${GREEN}[OK]${NC} %s\n" "$1"
}

log_warn() {
  printf "${YELLOW}[WARN]${NC} %s\n" "$1"
}

log_error() {
  printf "${RED}[ERROR]${NC} %s\n" "$1" >&2
}

is_macos() {
  [[ "$(uname -s)" == "Darwin" ]]
}

is_linux() {
  [[ "$(uname -s)" == "Linux" ]]
}

ensure_dir() {
  local dir="$1"
  if [[ ! -d "$dir" ]]; then
    mkdir -p "$dir"
    log_info "Created directory: $dir"
  fi
}

# Creates a symbolic link.
# Usage: link_file "source_path" "target_path"
link_file() {
  local src="$1"
  local dst="$2"

  if [[ ! -e "$src" ]]; then
    log_warn "Source file not found, skipping: $src"
    return
  fi

  # Create parent directory if it doesn't exist
  ensure_dir "$(dirname "$dst")"

  if [[ -L "$dst" ]]; then
    # Check if it points to the correct location
    local current_target
    current_target=$(readlink "$dst")
    if [[ "$current_target" == "$src" ]]; then
      # log_info "Already linked: $dst -> $src"
      return
    fi
    log_warn "Updating link: $dst -> $src (was $current_target)"
  elif [[ -e "$dst" ]]; then
    log_warn "File exists and is not a symlink: $dst. Backing up..."
    mv "$dst" "${dst}.bak.$(date +%s)"
  fi

  ln -sf "$src" "$dst"
  log_success "Linked: $dst -> $src"
}

# Copies a file.
# Usage: copy_file "source_path" "target_path"
copy_file() {
  local src="$1"
  local dst="$2"

  if [[ ! -e "$src" ]]; then
    log_warn "Source file not found, skipping: $src"
    return
  fi

  ensure_dir "$(dirname "$dst")"

  if [[ -e "$dst" ]]; then
    # Simple check to avoid unnecessary copies (could use cmp)
    if cmp -s "$src" "$dst"; then
      return
    fi
    log_warn "Overwriting file: $dst"
  fi

  cp "$src" "$dst"
  log_success "Copied: $dst"
}

# ------------------------------------------------------------------------------
# Core Modules
# ------------------------------------------------------------------------------

setup_antidote() {
  local mode="${1:-install}"
  log_info "Setting up Antidote..."
  local antidote_dir="${TARGET_DIR}/.antidote"
  
  if [[ ! -d "$antidote_dir" ]]; then
    log_info "Cloning Antidote..."
    git clone --depth=1 https://github.com/mattmc3/antidote.git "$antidote_dir"
  elif [[ "$mode" == "update" ]]; then
    log_info "Updating Antidote and zsh plugins..."
    (source "${antidote_dir}/antidote.zsh" && antidote update) ||
      log_warn "failed to update Antidote"
  else
    log_info "Antidote already installed."
  fi

  local custom_dst="${antidote_dir}/custom"
  local custom_src="${SETTING_FILES}/dots/.antidote/custom"

  # Link themes and plugins
  for type in themes plugins; do
    if [[ -d "${custom_src}/${type}" ]]; then
      for f in "${custom_src}/${type}"/*; do
        link_file "$f" "${custom_dst}/${type}/$(basename "$f")"
      done
    fi
  done
}

setup_gtk() {
  if ! is_linux; then return; fi
  log_info "Setting up GTK (Linux)..."
  
  local vi_theme_src="${SETTING_FILES}/Vi"
  local themes_dir="${TARGET_DIR}/.themes"
  
  link_file "$vi_theme_src" "${themes_dir}/Vi"
}

setup_binaries() {
  log_info "Setting up binaries..."
  local src_bin="${SETTING_FILES}/bin"
  local dst_bin="${TARGET_DIR}/bin" # User's ~/bin

  ensure_dir "${TARGET_DIR}/.local/bin" # Kept from original script
  
  if [[ -d "$src_bin" ]]; then
    for f in "$src_bin"/*; do
      link_file "$f" "${dst_bin}/$(basename "$f")"
    done
  fi
}


setup_configs() {
  log_info "Setting up configurations in .config..."
  
  local config_src="${SETTING_FILES}/.config"
  
  if [[ ! -d "$config_src" ]]; then
    log_warn "No .config directory found in settingfiles."
    return
  fi

  for config in "$config_src"/*; do
    local name
    name=$(basename "$config")

    # Special handling for Karabiner
    if [[ "$name" == "karabiner" ]]; then
      setup_karabiner
      continue
    fi

    # ~/.config/herdr also holds herdr's sockets, logs and session state
    if [[ "$name" == "herdr" ]]; then
      link_file "${config}/config.toml" "${XDG_CONFIG_HOME}/herdr/config.toml"
      continue
    fi

    # Default: Link the directory
    link_file "$config" "${XDG_CONFIG_HOME}/${name}"
  done
}

setup_karabiner() {
  log_info "Setting up Karabiner..."
  local src="${SETTING_FILES}/.config/karabiner"
  local dst="${XDG_CONFIG_HOME}/karabiner"

  ensure_dir "${dst}"
  ensure_dir "${dst}/assets/complex_modifications"

  # Link complex modifications if they exist in source
  # Original script only created the dir. I assume we want to link assets if present?
  # Original script: mkdir .../complex_modifications/ (and that's it?)
  # But later it did `migrate`, which might have tried to link things.
  # Looking at file tree: settingfiles/.config/karabiner/assets/complex_modifications/macos.json
  # So we probably want to link the `assets` folder or subfolders.

  # Strategy: Link `assets` folder if possible, otherwise link subfiles.
  # To be safe and follow the "copy json" pattern:

  # 1. Copy karabiner.json
  copy_file "${src}/karabiner.json" "${dst}/karabiner.json"

  # 2. Link assets directory (simpler than deep linking)
  link_file "${src}/assets" "${dst}/assets"
}

setup_dotfiles() {
  log_info "Setting up dotfiles..."
  local dots_src="${SETTING_FILES}/dots"

  if [[ -d "$dots_src" ]]; then
    # Enable dotglob to match hidden files
    setopt local_options dotglob
    for f in "$dots_src"/*; do
      local name
      name=$(basename "$f")
      # Skip . and ..
      if [[ "$name" == "." || "$name" == ".." ]]; then continue; fi

      link_file "$f" "${TARGET_DIR}/${name}"
    done
  fi
}

setup_xinitrc() {
  if ! is_linux; then return; fi
  log_info "Setting up .xinitrc (Linux)..."
  # Original script copied it.
  copy_file "${SETTING_FILES}/.xinitrc" "${TARGET_DIR}/.xinitrc"
}

setup_claude() {
  log_info "Setting up Claude Code user config..."
  local src="${SETTING_FILES}/claude"
  local dst="${TARGET_DIR}/.claude"

  [[ -d "$src" ]] || return

  ensure_dir "${dst}/hooks"
  ensure_dir "${dst}/feedback"

  # Linked file by file, never as a directory: ~/.claude/hooks also holds
  # scripts other tools install (herdr), and ~/.claude/feedback holds the hooks'
  # own state files, which must not land in this repo.
  local f
  for f in "${src}/hooks"/*(N); do
    link_file "$f" "${dst}/hooks/${f:t}"
  done
  for f in "${src}/feedback"/*(N); do
    link_file "$f" "${dst}/feedback/${f:t}"
  done

  # The hook entries in ~/.claude/settings.json come from .rulesync/hooks.json
  # via setup_rulesync. An entry removed from there is dropped on generate;
  # entries other tools registered (rtk) are kept.
}

setup_claude_plugins() {
  local mode="${1:-install}"
  log_info "Setting up Claude Code plugins and skills..."

  local manifest="${SETTING_FILES}/claude/plugins.tsv"
  [[ -f "$manifest" ]] || return

  if ! command -v claude &>/dev/null; then
    log_warn "claude CLI not found; skipping plugin setup"
    return
  fi

  local settings="${TARGET_DIR}/.claude/settings.json"
  local kind source target marketplace plugin
  local -a installed_skills=()

  # The manifest is read from fd 3: npx, claude and git read stdin and would
  # swallow the remaining entries.
  while IFS=$'\t' read -r -u 3 kind source target; do
    [[ -z "$kind" || "$kind" == \#* ]] && continue

    case "$kind" in
      marketplace)
        # Resolve by repo, not by name: the same marketplace may already be
        # registered locally under a different name.
        marketplace=""
        if [[ -f "$settings" ]] && command -v jq &>/dev/null; then
          marketplace=$(jq -r --arg repo "$source" \
            '(.extraKnownMarketplaces // {}) | to_entries[]
             | select(.value.source.repo == $repo) | .key' "$settings" 2>/dev/null | head -1)
        fi

        if [[ -z "$marketplace" ]]; then
          claude plugin marketplace add "$source" --scope user
          marketplace="${target##*@}"
        fi

        plugin="${target%%@*}"
        if [[ -f "$settings" ]] && command -v jq &>/dev/null &&
          jq -e --arg k "${plugin}@${marketplace}" \
            '(.enabledPlugins // {}) | has($k)' "$settings" &>/dev/null; then
          if [[ "$mode" == "update" ]]; then
            # the plugin's latest version is whatever the local marketplace copy lists
            log_info "Updating plugin: ${plugin}@${marketplace}"
            { claude plugin marketplace update "$marketplace" &&
              claude plugin update "${plugin}@${marketplace}" } ||
              log_warn "failed to update plugin ${plugin}@${marketplace}"
          else
            log_info "plugin already installed: ${plugin}@${marketplace}"
          fi
        else
          claude plugin install "${plugin}@${marketplace}"
        fi
        ;;

      skill)
        # --agent '*' installs into ~/.agents/skills and links it into every
        # agent that reads from there, so a skill is not Claude-only.
        if [[ -d "${TARGET_DIR}/.agents/skills/${target}" ]]; then
          if [[ "$mode" == "update" ]]; then
            installed_skills+=("$target")
          else
            log_info "skill already installed: ${target}"
          fi
        else
          npx -y skills add "$source" --skill "$target" --agent '*' --global --yes
        fi
        ;;

      gist)
        # The skills CLI cannot install from a gist. A gist clones as a
        # repository with SKILL.md at its root, which is a skill folder as is.
        if [[ -d "${TARGET_DIR}/.agents/skills/${target}" ]]; then
          if [[ "$mode" == "update" ]]; then
            log_info "Updating skill: ${target}"
            git -C "${TARGET_DIR}/.agents/skills/${target}" pull --ff-only --quiet ||
              log_warn "failed to update skill ${target}"
          else
            log_info "skill already installed: ${target}"
          fi
        else
          git clone --quiet "$source" "${TARGET_DIR}/.agents/skills/${target}"
        fi
        # Claude Code reads ~/.claude/skills, not ~/.agents/skills
        link_file "${TARGET_DIR}/.agents/skills/${target}" "${TARGET_DIR}/.claude/skills/${target}"
        ;;

      *)
        log_warn "unknown entry kind in ${manifest}: ${kind}"
        ;;
    esac
  done 3< "$manifest"

  # one call, so each source repository is fetched once
  if (( ${#installed_skills} )); then
    log_info "Updating skills: ${installed_skills[*]}"
    npx -y skills update "${installed_skills[@]}" --global --yes ||
      log_warn "failed to update skills"
  fi

  log_success "Claude plugins and skills ensured"
}

setup_herdr_plugins() {
  local mode="${1:-install}"
  log_info "Setting up herdr plugins..."

  if ! command -v herdr &>/dev/null; then
    log_warn "herdr not found; skipping herdr plugins"
    return
  fi

  # herdr names a tab only when something sets its name; this plugin names
  # tabs from what they run (git branch, Claude Code session, process)
  if [[ "$(herdr plugin list 2>/dev/null)" == *herdr.auto-title* ]]; then
    if [[ "$mode" != "update" ]]; then
      log_info "herdr plugin already installed: herdr.auto-title"
      return
    fi
    log_info "Updating herdr plugin: herdr.auto-title"
    if ! herdr plugin update herdr.auto-title --yes; then
      log_warn "failed to update herdr plugin herdr.auto-title"
      return
    fi
  elif ! herdr plugin install kryptamine/herdr-auto-title --ref stable --yes; then
    log_warn "failed to install herdr plugin herdr.auto-title"
    return
  fi

  # starts or reloads it now; otherwise it starts with the next herdr server
  herdr plugin action invoke herdr.auto-title.restart >/dev/null 2>&1 ||
    log_info "herdr server not running; herdr.auto-title starts with it"
}

setup_rtk() {
  # rtk compresses the command output Claude Code and Cursor read. The
  # installer fetches the latest release every time, so a rerun updates.
  log_info "Installing the latest rtk..."

  # the installer drops the binary here without touching PATH
  path=("${HOME}/.local/bin" $path)

  if ! curl -fsSL https://raw.githubusercontent.com/rtk-ai/rtk/refs/heads/master/install.sh | sh; then
    command -v rtk &>/dev/null || { log_warn "failed to install rtk"; return }
    log_warn "failed to update rtk; keeping the installed one"
  fi

  # rtk owns its hook entries; rulesync keeps them on generate
  # (preserveUnownedHooks in rulesync.jsonc). --hook-only: the default also
  # adds a reference to ~/.claude/CLAUDE.md, which rulesync generates.
  rtk init -g --hook-only --auto-patch </dev/null >/dev/null ||
    log_warn "failed to register the rtk hook for Claude Code"
  rtk init -g --agent cursor --auto-patch </dev/null >/dev/null ||
    log_warn "failed to register the rtk hook for Cursor"
}

setup_rulesync() {
  log_info "Setting up rulesync..."

  # the installer drops the binary here without touching PATH
  path=("${HOME}/.rulesync/bin" $path)

  # the installer fetches the latest release every time, so a rerun updates
  log_info "Installing the latest rulesync..."
  if ! curl -fsSL https://github.com/dyoshikawa/rulesync/releases/latest/download/install.sh | bash; then
    command -v rulesync &>/dev/null || { log_error "failed to install rulesync"; return 1 }
    log_warn "failed to update rulesync; keeping the installed one"
  fi

  log_info "Synchronizing AI tool configurations..."
  "${REPO_ROOT}/bin/rulesync-generate"
}

# ------------------------------------------------------------------------------
# Main Execution
# ------------------------------------------------------------------------------

usage() {
  cat <<'EOF'
Usage: setup.sh [update-plugins]

  (no args)        Install configs, links, tools, and any missing plugins
  update-plugins   Update app plugins (Antidote/zsh, Claude Code/skills, herdr)
EOF
}

update_plugins() {
  log_info "Updating app plugins..."
  setup_antidote update
  setup_claude_plugins update
  setup_herdr_plugins update
  log_success "Plugin update complete!"
}

main() {
  case "${1:-}" in
    "")
      ;;
    update-plugins|--update-plugins)
      if (( $# > 1 )); then
        log_error "unexpected arguments: ${*:2}"
        usage >&2
        return 1
      fi
      update_plugins
      return
      ;;
    -h|--help)
      usage
      return
      ;;
    *)
      log_error "unknown command: $1"
      usage >&2
      return 1
      ;;
  esac

  log_info "Starting setup..."
  log_info "OS: $(uname -s)"
  log_info "Repo Root: ${REPO_ROOT}"

  setup_antidote
  setup_binaries
  setup_configs
  setup_dotfiles
  if is_linux; then
    setup_gtk
    setup_xinitrc
  fi
  setup_claude
  setup_claude_plugins
  setup_herdr_plugins
  setup_rtk
  setup_rulesync

  log_success "Setup complete!"
}

main "$@"
