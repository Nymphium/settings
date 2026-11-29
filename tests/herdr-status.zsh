#!/usr/bin/env zsh
set -euo pipefail

# Runs each herdr tab bar segment on this machine, then again as on macOS with
# fake macOS commands on PATH, and validates the herdr config that uses them.
readonly REPO_ROOT="${0:a:h:h}"
readonly STATUS="${REPO_ROOT}/settingfiles/bin/herdr-status"

sandbox="$(mktemp -d)"
trap 'rm -rf "${sandbox}"' EXIT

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

# "<icon> N%" with N from 0 to 100
is_percent() {
  [[ "$1" =~ '^[^ ]+ ([0-9]+)%$' ]] && (( match[1] <= 100 ))
}

# --- this machine ---
check "cpu prints a percentage" is_percent "$("${STATUS}" cpu)"
check "mem prints a percentage" is_percent "$("${STATUS}" mem)"
check "host prints the short hostname after an icon" \
  test "$("${STATUS}" host | cut -d' ' -f2-)" = "${HOST%%.*}"

battery="$("${STATUS}" battery)"
if [[ -n "$(print -l /sys/class/power_supply/BAT*(N))" || "${OSTYPE}" == darwin* ]]; then
  check "battery prints a percentage" is_percent "${battery}"
else
  check "battery prints nothing without a battery, so herdr hides it" test -z "${battery}"
fi

if command -v herdr &>/dev/null && command -v jq &>/dev/null && herdr workspace list &>/dev/null; then
  workspaces="$(herdr workspace list)"
  check "workspace prints the active workspace's name from the running herdr" test \
    "$(HERDR_ACTIVE_WORKSPACE_ID="$(jq -r '.result.workspaces[] | select(.focused) | .workspace_id' <<<"${workspaces}")" "${STATUS}" workspace | cut -d' ' -f2-)" \
    = "$(jq -r '.result.workspaces[] | select(.focused) | .label' <<<"${workspaces}")"
else
  print -r -- "skip workspace against a running herdr (needs herdr and jq)"
fi
check "workspace prints nothing outside herdr" test -z "$(env -u HERDR_ACTIVE_WORKSPACE_ID "${STATUS}" workspace)"
check "an unknown segment fails" test "$("${STATUS}" nope &>/dev/null && print 0 || print $?)" -ne 0

# --- as on macOS: outputs as those commands print them ---
fake="${sandbox}/bin"
mkdir -p "${fake}"
fake_command() {
  printf '#!/bin/sh\n%s\n' "$2" > "${fake}/$1"
  chmod +x "${fake}/$1"
}
fake_command uname 'echo Darwin'
fake_command sysctl 'echo 8'
fake_command ps 'printf " 50.0\n 30.0\n  0.0\n"'
fake_command memory_pressure 'printf "The system has 17179869184 (4194304 pages with a page size of 4096).\n\nSystem-wide memory free percentage: 57%%\n"'
fake_command pmset 'printf "Now drawing from '"'"'%s'"'"'\n" "${FAKE_SOURCE:-AC Power}"; [ -n "$FAKE_BATTERY" ] && printf " -InternalBattery-0 (id=4653155)\t%s remaining present: true\n" "$FAKE_BATTERY"; true'
fake_command herdr 'echo '"'"'{"id":"cli:workspace:get","result":{"type":"workspace_info","workspace":{"active_tab_id":"w1:t1","focused":true,"label":"設定 repo","tokens":{"topic":"x"},"workspace_id":"w1"}}}'"'"
macos() { PATH="${fake}:${PATH}" "${STATUS}" "$@" }

check "macOS cpu averages ps over hw.ncpu" test "$(macos cpu)" = $' 10%'
check "macOS mem is 100 minus memory_pressure's free percentage" test "$(macos mem)" = $'\U000F035B 43%'
check "macOS battery shows the charging icon while charging" \
  test "$(FAKE_BATTERY='93%; charging; 0:11' macos battery)" = $'\U000F0084 93%'
check "macOS battery shows the plain icon while discharging" \
  test "$(FAKE_SOURCE='Battery Power' FAKE_BATTERY='68%; discharging; 12:39' macos battery)" = $'\U000F0079 68%'
check "macOS battery prints nothing on a Mac without a battery" test -z "$(macos battery)"
check "workspace reads the label from herdr's JSON" \
  test "$(HERDR_ACTIVE_WORKSPACE_ID=w1 HERDR_BIN_PATH="${fake}/herdr" "${STATUS}" workspace)" = $' 設定 repo'

check "herdr accepts the config" \
  test "$(HERDR_CONFIG_PATH="${REPO_ROOT}/settingfiles/.config/herdr/config.toml" herdr config check 2>&1)" = "config: ok"

((failures == 0))
