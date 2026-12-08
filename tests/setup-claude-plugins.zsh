#!/usr/bin/env zsh
set -euo pipefail

# Runs setup.sh's setup_claude_plugins against a fake $HOME and a scratch
# manifest, with fake npx, claude and git that read stdin as the real ones can.
readonly REPO_ROOT="${0:a:h:h}"

sandbox="$(mktemp -d)"
trap 'rm -rf "${sandbox}"' EXIT
home="${sandbox}/home"
repo="${sandbox}/repo"
fake="${sandbox}/bin"
mkdir -p "${home}" "${repo}/settingfiles/claude" "${fake}"

# only the function under test runs, not the whole setup
awk '/^main "\$@"$/ {print "setup_claude_plugins"; next} {print}' \
  "${REPO_ROOT}/setup.sh" > "${repo}/setup.sh"

calls="${sandbox}/calls"
fake_command() {
  printf '#!/bin/sh\ncat >/dev/null\necho "%s $*" >> "%s"\n%s\n' "$1" "${calls}" "$2" > "${fake}/$1"
  chmod +x "${fake}/$1"
}
fake_command claude ':'
# npx -y skills add <source> --skill <name> ...
fake_command npx '[ "$3" = add ] && mkdir -p "$HOME/.agents/skills/$6"; true'
# git clone --quiet <source> <dir>
fake_command git '[ "$1" = clone ] && mkdir -p "$4" && touch "$4/SKILL.md"; true'

print -r -- $'# comment\nmarketplace\texample/mk\tplug@mk
skill\thttps://example.com/a\tfirst
skill\thttps://example.com/a\tsecond
gist\thttps://example.com/g.git\tthird
skill\thttps://example.com/b\tfourth' > "${repo}/settingfiles/claude/plugins.tsv"

typeset -i failures=0
check() {
  local description=$1
  shift
  if "$@" &>/dev/null; then
    print -r -- "ok   ${description}"
  else
    print -r -- "FAIL ${description}"
    failures+=1
  fi
}

HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" </dev/null >/dev/null

for skill in first second third fourth; do
  check "installs ${skill} even though earlier installs read stdin" test -d "${home}/.agents/skills/${skill}"
done
check "links the gist skill into ~/.claude/skills" \
  test "$(readlink "${home}/.claude/skills/third")" = "${home}/.agents/skills/third"
check "a fresh install updates nothing" test -z "$(grep -e ' update ' -e ' pull ' "${calls}")"

check "a fresh install adds the marketplace and installs its plugin" \
  test "$(grep '^claude ' "${calls}")" = $'claude plugin marketplace add example/mk --scope user\nclaude plugin install plug@mk'

# what the real claude records once a plugin is installed
print -r -- '{"extraKnownMarketplaces":{"mk":{"source":{"repo":"example/mk"}}},"enabledPlugins":{"plug@mk":true}}' \
  > "${home}/.claude/settings.json"

: > "${calls}"
HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" </dev/null >/dev/null

check "a rerun installs nothing again" test -z "$(grep -e ' add ' -e ' clone ' -e ' install ' "${calls}")"
check "a rerun updates the installed plugin from a refreshed marketplace" \
  test "$(grep '^claude ' "${calls}")" = $'claude plugin marketplace update mk\nclaude plugin update plug@mk'
check "a rerun updates the installed skills in one skills CLI call" \
  test "$(grep '^npx .* update ' "${calls}")" = "npx -y skills update first second fourth --global --yes"
check "a rerun pulls the gist skill" \
  test "$(grep ' pull ' "${calls}")" = "git -C ${home}/.agents/skills/third pull --ff-only --quiet"

((failures == 0))
