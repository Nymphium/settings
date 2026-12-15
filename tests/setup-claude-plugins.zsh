#!/usr/bin/env zsh
set -euo pipefail

# Exercises setup.sh's public CLI against a fake $HOME and a scratch repo,
# with fake external CLIs that consume stdin as the real ones can.
readonly REPO_ROOT="${0:a:h:h}"

sandbox="$(mktemp -d)"
trap 'rm -rf "${sandbox}"' EXIT
home="${sandbox}/home"
repo="${sandbox}/repo"
fake="${sandbox}/bin"
mkdir -p "${home}" "${repo}/settingfiles/claude" "${repo}/settingfiles/Vi" "${repo}/bin" "${fake}"
print -r -- 'exec i3' > "${repo}/settingfiles/.xinitrc"

cp "${REPO_ROOT}/setup.sh" "${repo}/setup.sh"
printf '#!/bin/sh\nexit 0\n' > "${repo}/bin/rulesync-generate"
chmod +x "${repo}/setup.sh" "${repo}/bin/rulesync-generate"

calls="${sandbox}/calls"
fake_command() {
  printf '#!/bin/sh\ncat >/dev/null\necho "%s $*" >> "%s"\n%s\n' "$1" "${calls}" "$2" > "${fake}/$1"
  chmod +x "${fake}/$1"
}
fake_command claude ':'
# npx -y skills add <source> --skill <name> ...
fake_command npx '[ "$3" = add ] && mkdir -p "$HOME/.agents/skills/$6"; true'
fake_command git '
if [ "$1" = clone ]; then
  eval "dst=\${$#}"
  mkdir -p "$dst"
  touch "$dst/SKILL.md"
  printf "antidote() { echo \"antidote \$*\" >> \"%s\"; }\n" "'"${calls}"'" > "$dst/antidote.zsh"
fi
true
'
herdr_state="${sandbox}/herdr-installed"
fake_command herdr '
if [ "$1" = plugin ] && [ "$2" = list ]; then
  [ -f "'"${herdr_state}"'" ] && echo "- herdr.auto-title enabled"
elif [ "$1" = plugin ] && [ "$2" = install ]; then
  touch "'"${herdr_state}"'"
fi
true
'
fake_command curl ':'
fake_command rtk ':'
fake_command rulesync ':'
fake_command uname 'echo "${FAKE_OS:-Darwin}"'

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
check "clones Antidote on fresh setup" test -d "${home}/.antidote"
check "installs herdr.auto-title on fresh setup" \
  grep -qx 'herdr plugin install kryptamine/herdr-auto-title --ref stable --yes' "${calls}"
check "does not set up tmux plugins" test ! -e "${home}/.tmux"
check "skips GTK theme on macOS" test ! -e "${home}/.themes/Vi"
check "skips .xinitrc on macOS" test ! -e "${home}/.xinitrc"
check "a fresh install updates nothing" test -z "$(grep -E ' (update|pull) ' "${calls}")"

check "a fresh install adds the marketplace and installs its plugin" \
  test "$(grep '^claude ' "${calls}")" = $'claude plugin marketplace add example/mk --scope user\nclaude plugin install plug@mk'

# what the real claude records once a plugin is installed
print -r -- '{"extraKnownMarketplaces":{"mk":{"source":{"repo":"example/mk"}}},"enabledPlugins":{"plug@mk":true}}' \
  > "${home}/.claude/settings.json"

: > "${calls}"
HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" </dev/null >/dev/null

check "a rerun of setup.sh installs nothing again" \
  test -z "$(grep -E '^(git|claude|npx|herdr) .* (add|clone|install) ' "${calls}")"
check "a rerun of setup.sh updates no plugins" \
  test -z "$(grep -E '^(git|claude|npx|herdr|antidote) .* (update|pull)' "${calls}")"

: > "${calls}"
HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" update-plugins </dev/null >/dev/null

check "update-plugins updates Antidote and its zsh bundles" \
  grep -qx 'antidote update' "${calls}"
check "update-plugins updates the Claude plugin from a refreshed marketplace" \
  test "$(grep '^claude ' "${calls}")" = $'claude plugin marketplace update mk\nclaude plugin update plug@mk'
check "update-plugins updates the installed skills in one skills CLI call" \
  test "$(grep '^npx .* update ' "${calls}")" = "npx -y skills update first second fourth --global --yes"
check "update-plugins pulls the gist skill" \
  test "$(grep '^git ' "${calls}")" = "git -C ${home}/.agents/skills/third pull --ff-only --quiet"
check "update-plugins updates and restarts herdr.auto-title" \
  test "$(grep -E '^herdr plugin (update|action) ' "${calls}")" = $'herdr plugin update herdr.auto-title --yes\nherdr plugin action invoke herdr.auto-title.restart'
check "update-plugins skips non-plugin tool installers" \
  test -z "$(grep -E '^(curl|rtk) ' "${calls}")"

check "an unknown argument fails" \
  test "$(HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" unknown-cmd &>/dev/null && print 0 || print $?)" -ne 0

FAKE_OS=Linux HOME="${home}" PATH="${fake}:${PATH}" zsh "${repo}/setup.sh" </dev/null >/dev/null
check "installs GTK theme on Linux" test "$(readlink "${home}/.themes/Vi")" = "${repo}/settingfiles/Vi"
check "copies .xinitrc on Linux" test -f "${home}/.xinitrc"

((failures == 0))
