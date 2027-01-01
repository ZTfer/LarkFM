#!/usr/bin/env bash
# Overnight environment safety preflight. Refuse to start if production
# credentials, signing identities, or notary profiles are present.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JSON=0
DRY_RUN=0
UNSAFE=0
WARN=0

usage() {
  cat <<'EOF'
usage:
  bash scripts/overnight_preflight.sh
  bash scripts/overnight_preflight.sh --json
  bash scripts/overnight_preflight.sh --dry-run
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json) JSON=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

findings=()
notes=()

add_finding() {
  findings+=("$1")
  UNSAFE=1
}

add_note() {
  notes+=("$1")
}

has_value() {
  local name="$1"
  local value="${!name-}"
  [[ -n "$value" ]]
}

check_env_secrets() {
  local name
  for name in \
    SUPABASE_SERVICE_ROLE_KEY \
    SUPABASE_SERVICE_ROLE \
    SUPABASE_SECRET_KEY \
    SUPABASE_ACCESS_TOKEN \
    SUPABASE_DB_PASSWORD \
    LARKFM_SUPABASE_SERVICE_ROLE_KEY
  do
    if has_value "$name"; then
      add_finding "production credential in environment: $name"
    fi
  done

  if has_value SUPABASE_URL; then
    case "${SUPABASE_URL}" in
      *localhost*|*127.0.0.1*|*0.0.0.0*)
        add_note "SUPABASE_URL points at a local host"
        ;;
      *)
        add_finding "SUPABASE_URL is set to a non-local project"
        ;;
    esac
  fi
}

check_env_files() {
  local file
  for file in "$ROOT/.env" "$ROOT/.env.local" "$ROOT/supabase/.env"; do
    [[ -f "$file" ]] || continue
    if grep -Eiq 'SERVICE_ROLE|SUPABASE_SERVICE_ROLE' "$file"; then
      add_finding "service role material present in $(basename "$file")"
    fi
  done
}

check_linked_project() {
  local ref_file="$ROOT/supabase/.temp/project-ref"
  if [[ -f "$ref_file" ]]; then
    add_finding "linked Supabase project-ref is present"
  fi
}

check_notary_env() {
  local name
  for name in \
    NOTARYTOOL_KEYCHAIN_PROFILE \
    NOTARY_KEYCHAIN_PROFILE \
    AC_PASSWORD \
    APPLE_APP_SPECIFIC_PASSWORD \
    APP_STORE_CONNECT_API_KEY \
    APP_STORE_CONNECT_ISSUER_ID \
    APP_STORE_CONNECT_KEY_ID
  do
    if has_value "$name"; then
      add_finding "notarization credential in environment: $name"
    fi
  done
}

check_macos_signing() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    add_note "not macOS; skipped codesigning identity check"
    return
  fi
  if ! command -v security >/dev/null 2>&1; then
    add_note "security tool not found; skipped codesigning identity check"
    return
  fi

  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  if printf '%s\n' "$identities" | grep -Eq 'Developer ID (Application|Installer)|3rd Party Mac Developer|Mac App Distribution|Apple Distribution'; then
    add_finding "Apple release signing identity is present in the keychain"
  else
    add_note "no Developer ID or Mac App Store signing identity found"
  fi

  if printf '%s\n' "$identities" | grep -q '0 valid identities found'; then
    add_note "security find-identity reported 0 valid identities"
  fi
}

check_notary_profiles() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    add_note "not macOS; skipped notarytool profile check"
    return
  fi
  if ! command -v security >/dev/null 2>&1; then
    add_note "security tool not found; skipped notarytool profile check"
    return
  fi

  if security find-generic-password -s "com.apple.gke.notary.tool" >/dev/null 2>&1; then
    add_finding "notarytool keychain profile is present"
    return
  fi
  if security find-generic-password -l "com.apple.gke.notary.tool" >/dev/null 2>&1; then
    add_finding "notarytool keychain profile is present"
    return
  fi

  # Data-protection keychain items may be invisible to `security`.
  # Probe common profile names without printing secrets.
  if command -v xcrun >/dev/null 2>&1; then
    local profile
    for profile in notarytool notarize AC_PASSWORD LarkFM larkfm; do
      if xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
        add_finding "notarytool keychain profile is usable: $profile"
        return
      fi
    done
  fi
  add_note "no notarytool keychain profile detected"
}

check_repo() {
  if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    add_finding "not a git repository"
    return
  fi
  if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then
    add_finding "working tree is not clean"
  else
    add_note "working tree is clean"
  fi
  if git -C "$ROOT" rev-parse --verify --quiet develop >/dev/null \
    || git -C "$ROOT" rev-parse --verify --quiet origin/develop >/dev/null; then
    add_note "develop is available"
  else
    add_finding "develop branch is not available"
  fi
}

check_env_secrets
check_env_files
check_linked_project
check_notary_env
check_macos_signing
check_notary_profiles
check_repo

json_escape() {
  python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()[:-1]))' <<<"$1"
}

if [[ "$JSON" -eq 1 ]]; then
  printf '{'
  printf '"ok": %s, ' "$([[ "$UNSAFE" -eq 0 ]] && echo true || echo false)"
  printf '"dry_run": %s, ' "$([[ "$DRY_RUN" -eq 1 ]] && echo true || echo false)"
  printf '"findings": ['
  local_i=0
  for item in "${findings[@]+"${findings[@]}"}"; do
    [[ "$local_i" -gt 0 ]] && printf ', '
    json_escape "$item" | tr -d '\n'
    local_i=$((local_i + 1))
  done
  printf '], "notes": ['
  local_i=0
  for item in "${notes[@]+"${notes[@]}"}"; do
    [[ "$local_i" -gt 0 ]] && printf ', '
    json_escape "$item" | tr -d '\n'
    local_i=$((local_i + 1))
  done
  printf ']}\n'
else
  echo "LarkFM overnight preflight"
  echo "root: $ROOT"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "mode: dry-run (checks only, no overnight tasks)"
  fi
  if [[ "${#notes[@]}" -gt 0 ]]; then
    echo "notes:"
    for item in "${notes[@]}"; do
      echo "  - $item"
    done
  fi
  if [[ "$UNSAFE" -eq 0 ]]; then
    echo "result: safe to start overnight run"
  else
    echo "result: unsafe; overnight run must not start"
    echo "findings:"
    for item in "${findings[@]}"; do
      echo "  - $item"
    done
  fi
fi

if [[ "$UNSAFE" -ne 0 ]]; then
  exit 1
fi
exit 0
