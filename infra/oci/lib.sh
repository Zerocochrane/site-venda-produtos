#!/usr/bin/env bash
# Shared helpers for setup.sh and destroy.sh. Not meant to be run directly.
# shellcheck disable=SC2034  # variables used by the scripts that source this file

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$SCRIPT_DIR/config.env}"
STATE_FILE="${STATE_FILE:-$SCRIPT_DIR/.state.env}"

# ---------------------------------------------------------------- output ----
if [[ -t 1 ]]; then
  C_BLUE=$'\033[1;34m'; C_GREEN=$'\033[1;32m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_OFF=$'\033[0m'
else
  C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi
step() { printf '\n%s==> %s%s\n' "$C_BLUE" "$*" "$C_OFF"; }
ok()   { printf '%s  ✓ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '%s  ! %s%s\n' "$C_YELLOW" "$*" "$C_OFF" >&2; }
die()  { printf '%s  ✗ %s%s\n' "$C_RED" "$*" "$C_OFF" >&2; exit 1; }

# ---------------------------------------------------------------- config ----
load_config() {
  [[ -f "$CONFIG_FILE" ]] || die "Missing $CONFIG_FILE. Copy config.env.example to config.env and fill it in."
  # shellcheck source=/dev/null
  source "$CONFIG_FILE"
  : "${OCI_PROFILE:=DEFAULT}" "${REGION:?REGION is required}" "${PREFIX:?PREFIX is required}"
  [[ "$PREFIX" =~ ^[a-z][a-z0-9]{1,14}$ ]] || die "PREFIX must be 2-15 lowercase letters/digits, starting with a letter."
  if [[ -z "${TENANCY_OCID:-}" ]]; then
    TENANCY_OCID="$(awk -v p="[$OCI_PROFILE]" '$0==p{f=1;next} /^\[/{f=0} f && $1 ~ /^tenancy/ {sub(/^[^=]*=[ \t]*/,""); print; exit}' "${OCI_CLI_CONFIG_FILE:-$HOME/.oci/config}" 2>/dev/null || true)"
  fi
  [[ -n "$TENANCY_OCID" ]] || die "TENANCY_OCID not set and not found in ~/.oci/config for profile $OCI_PROFILE."
}

require_tools() {
  local missing=()
  for t in oci jq curl gzip base64 awk sed; do command -v "$t" >/dev/null 2>&1 || missing+=("$t"); done
  ((${#missing[@]} == 0)) || die "Missing tools: ${missing[*]} (install the OCI CLI: https://docs.oracle.com/iaas/Content/API/SDKDocs/cliinstall.htm)"
}

# ------------------------------------------------------------------ state ---
state_get() { [[ -f "$STATE_FILE" ]] && awk -F= -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; exit}' "$STATE_FILE" || true; }
state_set() {
  touch "$STATE_FILE"; chmod 600 "$STATE_FILE"
  local tmp; tmp="$(mktemp)"
  awk -F= -v k="$1" '$1!=k' "$STATE_FILE" > "$tmp"; printf '%s=%s\n' "$1" "$2" >> "$tmp"; mv "$tmp" "$STATE_FILE"
}
state_del() { [[ -f "$STATE_FILE" ]] || return 0; local tmp; tmp="$(mktemp)"; awk -F= -v k="$1" '$1!=k' "$STATE_FILE" > "$tmp"; mv "$tmp" "$STATE_FILE"; }

# -------------------------------------------------------------------- OCI ---
# All calls go through this wrapper so profile and region are always explicit.
ocic() { oci --profile "$OCI_PROFILE" --region "$REGION" "$@"; }

# First non-deleted resource id with a given name in a list response.
# Usage: <list command json> | first_id <name> [name-field]
first_id() {
  local name="$1" field="${2:-display-name}"
  jq -r --arg n "$name" --arg f "$field" '
    [ (.data // [])[]
      | select(.[$f] == $n)
      | select((."lifecycle-state" // "ACTIVE") as $s
               | ($s != "TERMINATED" and $s != "TERMINATING" and $s != "DELETED" and $s != "DELETING")) ]
    | first | .id // empty' 2>/dev/null || true
}

# DNS labels: letters and digits, start with a letter, max 15 chars.
dns_label() { local l; l="$(printf '%s' "$1" | tr -cd 'a-z0-9')"; printf '%s' "${l:0:15}"; }

# OCI Container Registry host for the region, e.g. gru.ocir.io for São Paulo.
ocir_host() {
  local key
  key="$(ocic iam region list | jq -r --arg r "$REGION" '.data[] | select(.name == $r) | .key' | tr '[:upper:]' '[:lower:]')"
  [[ -n "$key" ]] || die "Could not find the region key for $REGION."
  printf '%s.ocir.io' "$key"
}

retry() { # retry <attempts> <sleep> <command...>
  local n="$1" s="$2"; shift 2
  local i
  for ((i = 1; i <= n; i++)); do "$@" && return 0; ((i < n)) && sleep "$s"; done
  return 1
}
