#!/usr/bin/env bash
# The staff functions, with real sign-ins, through the local gateway. Makes its
# own two shops and removes them again, so it is safe on a database in use.
set -euo pipefail
cd "$(dirname "$0")/../.."

env_json=$(supabase status --env)
get() { python3 -c "import json,sys; print(json.loads(sys.argv[1])['$1'])" "$env_json"; }
API=$(get API_URL); ANON=$(get ANON_KEY); SERVICE=$(get SERVICE_ROLE_KEY); DB=$(get DB_URL)
case "$API" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "not local: $API"; exit 1;; esac
fail=0; body=$(mktemp); PASSWORD=$(uuidgen); RUN=$$
sql() { psql "$DB" -qAt -c "$1"; }

cleanup() {
  sql "delete from auth.users where email like 'staff-$RUN-%'" || true
  sql "delete from profiles where tenant_id in (select id from tenants where name like 'staff-$RUN-%');
       delete from tenants where name like 'staff-$RUN-%'" || true
  rm -f "$body"
}
trap cleanup EXIT

call() { # call <function> <token> <json> → "<status> <body>"
  local code
  for _ in 1 2; do # The local runtime can drop a request while it restarts a worker.
    code=$(curl -s --max-time 30 -o "$body" -w '%{http_code}' -X POST "$API/functions/v1/$1" \
      -H "apikey: $ANON" -H 'Content-Type: application/json' -H "Authorization: Bearer $2" -d "$3")
    [ "$code" != 000 ] && break
  done
  printf '%s %s' "$code" "$(cat "$body")"
}
expect() { # expect <name> <status> <body-substring> <actual>
  if [[ "$4" == "$2 "*"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: $4"; fail=1; fi
}
same() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: wanted '$2', got '$3'"; fail=1; fi; }
sign_in() { # sign_in <who> → token, or nothing
  curl -s -X POST "$API/auth/v1/token?grant_type=password" -H "apikey: $ANON" -H 'Content-Type: application/json' \
    -d "{\"email\":\"staff-$RUN-$1@zynk.local\",\"password\":\"$PASSWORD\"}" |
    python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))'
}
person() { # person <who> <tenant> <role> → user id
  curl -s -o /dev/null -X POST "$API/auth/v1/admin/users" -H "apikey: $SERVICE" -H "Authorization: Bearer $SERVICE" \
    -H 'Content-Type: application/json' -d "{\"email\":\"staff-$RUN-$1@zynk.local\",\"password\":\"$PASSWORD\",\"email_confirm\":true}"
  sql "insert into profiles (user_id, tenant_id, role, display_name) select id, '$2', '$3', '$1'
    from auth.users where email = 'staff-$RUN-$1@zynk.local' returning user_id"
}

A=$(sql "insert into tenants (name) values ('staff-$RUN-a') returning id")
B=$(sql "insert into tenants (name) values ('staff-$RUN-b') returning id")
A_BRANCH=$(sql "insert into branches (tenant_id, name) values ('$A', 'Main') returning id")
OWNER=$(person owner "$A" Owner); CASHIER=$(person cashier "$A" Cashier); OTHER=$(person other "$B" Cashier)
OWNER_TOKEN=$(sign_in owner); CASHIER_TOKEN=$(sign_in cashier)

# ── Bug 20: the functions don't need the PIN columns ──
new="{\"email\":\"staff-$RUN-new@zynk.local\",\"password\":\"$PASSWORD\",\"name\":\"New\",\"role\":\"Cashier\",\"branch_ids\":[\"$A_BRANCH\"]}"
expect "create-staff-user: owner"            200 'created'  "$(call create-staff-user "$OWNER_TOKEN" "$new")"
expect "create-staff-user: cashier refused"  400 'Owner'    "$(call create-staff-user "$CASHIER_TOKEN" "$new")"
reset="{\"user_id_to_reset\":\"$CASHIER\",\"new_password\":\"$PASSWORD\"}"
expect "reset-staff-password: owner"         200 'updated'  "$(call reset-staff-password "$OWNER_TOKEN" "$reset")"
expect "reset-staff-password: other shop"    400 'Unauthorized' "$(call reset-staff-password "$OWNER_TOKEN" "${reset/$CASHIER/$OTHER}")"
CASHIER_TOKEN=$(sign_in cashier) # The reset ended the first sign-in.
edit="{\"user_id\":\"$CASHIER\",\"name\":\"Renamed\",\"role\":\"Manager\",\"branch_id\":\"$A_BRANCH\",\"branch_ids\":[\"$A_BRANCH\"],\"permissions\":[\"void_sales\"],\"phone\":\"0700\",\"address\":\"Here\"}"
expect "update-staff-user: owner"            200 'updated'  "$(call update-staff-user "$OWNER_TOKEN" "$edit")"
expect "update-staff-user: cashier refused"  400 'Owner'    "$(call update-staff-user "$CASHIER_TOKEN" "$edit")"

exit $fail
