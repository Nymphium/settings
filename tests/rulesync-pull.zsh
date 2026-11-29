#!/usr/bin/env zsh
set -euo pipefail

# Runs bin/rulesync-pull against a fake $HOME and a scratch copy of the repo,
# then checks what landed in the copy's .rulesync/. Needs rulesync on PATH.
readonly REPO_ROOT="${0:a:h:h}"

sandbox="$(mktemp -d)"
trap 'rm -rf "${sandbox}"' EXIT
home="${sandbox}/home"
repo="${sandbox}/repo"

mkdir -p "${repo}/bin" "${repo}/.rulesync"
cp "${REPO_ROOT}/bin/rulesync-pull" "${repo}/bin/"
cp "${REPO_ROOT}/.rulesync/.owned" "${repo}/.rulesync/"
print -r -- 'credentials/' > "${repo}/.rulesync/.aiignore"
print -r -- '{"mcpServers":{"kept":{"type":"stdio","command":"kept"}}}' > "${repo}/.rulesync/mcp.json"

mkdir -p "${home}/.claude/commands" "${home}/.cursor"
print -r -- 'review body' > "${home}/.claude/commands/review-pr.md"
for skill in project-context third-party synced/account-id/account-skill; do
  mkdir -p "${home}/.claude/skills/${skill}"
  printf -- '---\nname: %s\ndescription: d\n---\nbody\n' "${skill:t}" > "${home}/.claude/skills/${skill}/SKILL.md"
done
print -r -- '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo pulled-hook"}]}]}}' > "${home}/.claude/settings.json"
print -r -- '{"mcpServers":{"from-claude":{"type":"stdio","command":"c","env":{"TOKEN":"${TOKEN}"}}}}' > "${home}/.claude.json"
print -r -- '{"mcpServers":{"from-cursor":{"type":"stdio","command":"x"}}}' > "${home}/.cursor/mcp.json"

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

check "pull exits 0 although skills/synced has no SKILL.md of its own" \
  env HOME="${home}" "${repo}/bin/rulesync-pull"
check "owned command is imported" \
  grep -q 'review body' "${repo}/.rulesync/commands/review-pr.md"
check "owned skill is imported" \
  test -f "${repo}/.rulesync/skills/project-context/SKILL.md"
check "third-party skill is not imported" \
  test ! -e "${repo}/.rulesync/skills/third-party"
check "hooks are imported into the repo's hooks.json" \
  grep -q 'pulled-hook' "${repo}/.rulesync/hooks.json"
check "MCP servers from the repo, ~/.claude.json and Cursor are unioned" \
  test "$(jq -c '.mcpServers | keys' "${repo}/.rulesync/mcp.json" 2>/dev/null)" = '["from-claude","from-cursor","kept"]'
check "no .jsonc source is added beside the repo's .json sources" \
  test -z "$(print -l "${repo}"/.rulesync/*.jsonc(N))"
check "an empty imported .aiignore does not wipe the repo's" \
  grep -qx 'credentials/' "${repo}/.rulesync/.aiignore"
check "nothing is written to ~/.rulesync" \
  test ! -e "${home}/.rulesync"

# This repository is public: a literal key must stop the pull, not be committed.
print -r -- '{"mcpServers":{"leaky":{"type":"http","url":"https://x.example/mcp","headers":{"Authorization":"Bearer sk-literal"}}}}' > "${home}/.claude.json"
env HOME="${home}" "${repo}/bin/rulesync-pull" &>/dev/null && pull_status=0 || pull_status=$?
check "pull fails when an MCP header holds a literal value" \
  test "${pull_status}" -ne 0
check "the literal value is not written to the repo's mcp.json" \
  test -z "$(grep -l 'sk-literal' "${repo}/.rulesync/mcp.json")"

((failures == 0))
