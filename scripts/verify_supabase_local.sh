#!/usr/bin/env bash
# Apply local native-v1 migrations and run RLS tests. Never targets production.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN_NAME="${LARKFM_AGENT_RUN:-supabase-local}"
RUN_DIR="$ROOT/.agent-runs/$RUN_NAME"
LOG="$RUN_DIR/verify_supabase_local.log"
META="$RUN_DIR/verify_supabase_local.meta"
TEST_SQL="$ROOT/supabase/tests/native_sync_permissions.sql"
MIGRATION_DIR="$ROOT/supabase/migrations"
PG_BIN="${LARKFM_PG_BIN:-}"
STARTED_LOCAL_PG=0
PGDATA_DIR=""
DB_NAME="larkfm_verify"
DB_URL=""

mkdir -p "$RUN_DIR"

log() {
  printf '%s\n' "$*" | tee -a "$LOG"
}

fail() {
  log "error: $*"
  echo "exit_code: 1" >> "$META"
  exit 1
}

refuse_production() {
  local url="${1:-}"
  case "$url" in
    *supabase.co*|*pooler.supabase.com*|*amazonaws.com*)
      fail "refusing non-local database URL"
      ;;
  esac
}

find_pg_bin() {
  if [ -n "$PG_BIN" ] && [ -x "$PG_BIN/psql" ]; then
    return
  fi
  if command -v psql >/dev/null 2>&1; then
    PG_BIN="$(dirname "$(command -v psql)")"
    return
  fi
  for candidate in \
    /opt/homebrew/opt/postgresql@16/bin \
    /opt/homebrew/opt/postgresql@17/bin \
    /usr/local/opt/postgresql@16/bin \
    /usr/lib/postgresql/16/bin
  do
    if [ -x "$candidate/psql" ]; then
      PG_BIN="$candidate"
      return
    fi
  done
  fail "psql not found. Install local Postgres or set LARKFM_PG_BIN."
}

psql_cmd() {
  "$PG_BIN/psql" "$DB_URL" -v ON_ERROR_STOP=1 "$@"
}

start_ephemeral_postgres() {
  local port="${LARKFM_PG_PORT:-55432}"
  PGDATA_DIR="$(mktemp -d "${TMPDIR:-/tmp}/larkfm-pg.XXXXXX")"
  log "starting ephemeral postgres in $PGDATA_DIR on port $port"
  "$PG_BIN/initdb" -D "$PGDATA_DIR" --auth-local=trust --auth-host=trust -U postgres >/dev/null
  "$PG_BIN/pg_ctl" -D "$PGDATA_DIR" -l "$RUN_DIR/postgres.log" -o "-p $port -k $PGDATA_DIR" start >/dev/null
  STARTED_LOCAL_PG=1
  DB_URL="postgresql://postgres@127.0.0.1:${port}/postgres"
  local i=0
  while [ "$i" -lt 30 ]; do
    if "$PG_BIN/psql" "$DB_URL" -c 'select 1' >/dev/null 2>&1; then
      return
    fi
    i=$((i + 1))
    sleep 0.2
  done
  fail "ephemeral postgres did not become ready"
}

stop_ephemeral_postgres() {
  if [ "$STARTED_LOCAL_PG" -eq 1 ] && [ -n "$PGDATA_DIR" ]; then
    "$PG_BIN/pg_ctl" -D "$PGDATA_DIR" stop -m fast >/dev/null 2>&1 || true
    rm -rf "$PGDATA_DIR"
  fi
}

bootstrap_auth_stub() {
  log "ensuring local auth stub (roles, auth.users, auth.uid)"
  psql_cmd <<'SQL'
do $$ begin
  create role anon nologin;
exception when duplicate_object then null;
end $$;
do $$ begin
  create role authenticated nologin;
exception when duplicate_object then null;
end $$;
create schema if not exists auth;
create table if not exists auth.users (
  id uuid primary key,
  email text
);
create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;
grant select on auth.users to authenticated;
create extension if not exists pgcrypto;
SQL
}

apply_migrations() {
  local file
  for file in "$MIGRATION_DIR"/*.sql; do
    [ -f "$file" ] || continue
    log "applying $(basename "$file")"
    psql_cmd -f "$file"
  done
}

assert_rollback() {
  local leftover
  leftover="$(psql_cmd -Atc "select count(*) from auth.users where email like 'larkfm-policy-%'")"
  if [ "$leftover" != "0" ]; then
    fail "rollback left $leftover test users"
  fi
  leftover="$(psql_cmd -Atc "select count(*) from public.podcasts where itunes_id = 'rls-policy-test'")"
  if [ "$leftover" != "0" ]; then
    fail "rollback left catalog rows"
  fi
  log "rollback verified: test rows are gone"
}

{
  echo "command: bash scripts/verify_supabase_local.sh"
  echo "cwd: $ROOT"
  echo "started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$META"
: > "$LOG"

trap stop_ephemeral_postgres EXIT

refuse_production "${LOCAL_DATABASE_URL:-}"
find_pg_bin

if [ -n "${LOCAL_DATABASE_URL:-}" ]; then
  DB_URL="$LOCAL_DATABASE_URL"
  refuse_production "$DB_URL"
  log "using LOCAL_DATABASE_URL"
else
  start_ephemeral_postgres
fi

bootstrap_auth_stub
apply_migrations

log "running supabase/tests/native_sync_permissions.sql"
psql_cmd -f "$TEST_SQL"
assert_rollback

log "verify_supabase_local passed"
echo "finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$META"
echo "exit_code: 0" >> "$META"
trap - EXIT
stop_ephemeral_postgres
exit 0
