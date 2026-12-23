#!/usr/bin/env bash
# The staff functions, with real sign-ins, through the local gateway. Makes its
# own two shops and removes them again, so it is safe on a database in use.
# Takes about 2 minutes: the local runtime starts a worker for every request,
# and drops requests when many are sent at once.
set -euo pipefail
cd "$(dirname "$0")/../.."

env_json=$(supabase status --env)
get() { python3 -c "import json,sys; print(json.loads(sys.argv[1])['$1'])" "$env_json"; }
API=$(get API_URL); ANON=$(get ANON_KEY); SERVICE=$(get SERVICE_ROLE_KEY); DB=$(get DB_URL)
case "$API" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "not local: $API"; exit 1;; esac
tmp=$(mktemp -d); PASSWORD=$(uuidgen); RUN=$$
sql() { psql "$DB" -qAt -c "$1"; }

cleanup() {
  sql "delete from auth.users where email like 'staff-$RUN-%'" || true
  sql "delete from profiles where tenant_id in (select id from tenants where name like 'staff-$RUN-%');
       delete from tenants where name like 'staff-$RUN-%'" || true
  rm -rf "$tmp"
}
trap cleanup EXIT

call() { # call <function> <token> <json> → "<status> <body>"
  local code body; body=$(mktemp "$tmp/XXXXXX")
  for _ in 1 2; do # The local runtime can drop a request while it restarts a worker.
    code=$(curl -s --max-time 30 -o "$body" -w '%{http_code}' -X POST "$API/functions/v1/$1" \
      -H "apikey: $ANON" -H 'Content-Type: application/json' -H "Authorization: Bearer $2" -d "$3")
    [ "$code" != 000 ] && break
  done
  printf '%s %s' "$code" "$(cat "$body")"
}
rest() { # rest <method> <token> <table?query> <json> → "<status> <body>"
  local code body; body=$(mktemp "$tmp/XXXXXX")
  code=$(curl -s --max-time 30 -o "$body" -w '%{http_code}' -X "$1" "$API/rest/v1/$3" -H "apikey: $ANON" \
    -H 'Content-Type: application/json' -H "Authorization: Bearer $2" ${4:+-d "$4"})
  printf '%s %s' "$code" "$(cat "$body")"
}
expect() { # expect <name> <status> <body-substring> <actual>
  if [[ "$4" == "$2 "*"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: $4"; touch "$tmp/failed"; fi
}
same() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: wanted '$2', got '$3'"; touch "$tmp/failed"; fi; }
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
expect "update-staff-user: cashier refused"  403 'Owner'    "$(call update-staff-user "$CASHIER_TOKEN" "$edit")"

# ── Bugs 14 and 20, sent the way the app sends its changes ──
expect "a cashier can't read PINs"           403 '42501'    "$(rest GET "$CASHIER_TOKEN" 'profiles?select=pin_hash')"
rights='{"role":"Owner","permissions":["void_sales"],"tenant_id":"'$B'"}'
row() { sql "select role, permissions, tenant_id from profiles where user_id = '$CASHIER'"; }
before=$(row)
expect "own rights: accepted, not stuck"     204 ''         "$(rest PATCH "$CASHIER_TOKEN" "profiles?user_id=eq.$CASHIER" "$rights")"
same   "own rights: nothing changed"         "$before"      "$(row)"
second="{\"user_id\":\"$CASHIER\",\"tenant_id\":\"$A\",\"role\":\"Owner\"}"
expect "a second profile: refused"           403 '42501'    "$(rest POST "$CASHIER_TOKEN" profiles "$second")"
expect "older app's staff edit: not stuck"   204 ''         "$(rest PATCH "$OWNER_TOKEN" "profiles?user_id=eq.$CASHIER" '{"role":"Cashier","permissions":[]}')"

# ── Bug 15: only an Owner of the same shop, and never an Owner or yourself ──
status() { printf '{"userId":"%s","status":"%s"}' "$1" "$2"; }
state() { sql "select p.status, u.banned_until is not null and u.banned_until > now() from profiles p
  join auth.users u on u.id = p.user_id where p.user_id = '$1'"; }
CO_OWNER=$(person coowner "$A" Owner)
expect "block: other shop refused"           403 'not in your shop' "$(call manage-user-status "$OWNER_TOKEN" "$(status "$OTHER" blocked)")"
expect "edit: other shop refused"            403 'not in your shop' "$(call update-staff-user "$OWNER_TOKEN" "${edit/$CASHIER/$OTHER}")"
expect "block: by a cashier refused"         403 'Owner'    "$(call manage-user-status "$CASHIER_TOKEN" "$(status "$OTHER" blocked)")"
expect "block: without signing in refused"   401 ''         "$(call manage-user-status "$ANON" "$(status "$CASHIER" blocked)")"
expect "block: yourself refused"             403 'yourself' "$(call manage-user-status "$OWNER_TOKEN" "$(status "$OWNER" blocked)")"
expect "block: another Owner refused"        403 'Owner'    "$(call manage-user-status "$OWNER_TOKEN" "$(status "$CO_OWNER" blocked)")"
expect "edit: another Owner refused"         403 'Owner'    "$(call update-staff-user "$OWNER_TOKEN" "${edit/$CASHIER/$CO_OWNER}")"
expect "edit: can't make someone Owner"      400 'role'     "$(call update-staff-user "$OWNER_TOKEN" "${edit/Manager/Owner}")"
expect "block: unknown status refused"       400 'status'   "$(call manage-user-status "$OWNER_TOKEN" "$(status "$CASHIER" gone)")"
same   "block: other shop unchanged"         'active|f'     "$(state "$OTHER")"
same   "edit: other shop's sign-in the same" ''             "$(sql "select raw_user_meta_data->>'display_name' from auth.users where id = '$OTHER'")"
for s in blocked inactive deleted; do
  expect "$s: saved"                         200 'success'  "$(call manage-user-status "$OWNER_TOKEN" "$(status "$CASHIER" $s)")"
  same   "$s: sign-in is stopped"            "$s|t/"        "$(state "$CASHIER")/$(sign_in cashier)"
done
expect "active again"                        200 'success'  "$(call manage-user-status "$OWNER_TOKEN" "$(status "$CASHIER" active)")"
same   "active again: can sign in"           'active|f/yes' "$(state "$CASHIER")/$([ -n "$(sign_in cashier)" ] && echo yes)"
# A blocked Owner's token still works for up to an hour. It must not manage anyone.
sql "update profiles set status = 'blocked' where user_id = '$OWNER'"
expect "a blocked Owner can't manage staff"  403 'Owner'    "$(call manage-user-status "$OWNER_TOKEN" "$(status "$CASHIER" blocked)")"
sql "update profiles set status = 'active' where user_id = '$OWNER'"

# ── Bug 16: an Owner's staff changes are saved ──
expect "edit: accepted"                      200 'updated'  "$(call update-staff-user "$OWNER_TOKEN" "$edit")"
same   "edit: everything is saved" "Renamed|Manager|[\"void_sales\"]|$A_BRANCH|0700|Here" \
  "$(sql "select display_name, role, permissions, branch_id, phone, address from profiles where user_id = '$CASHIER'")"
B_BRANCH=$(sql "insert into branches (tenant_id, name) values ('$B', 'Main') returning id")
expect "edit: another shop's branch refused" 400 'branch'   "$(call update-staff-user "$OWNER_TOKEN" "${edit//$A_BRANCH/$B_BRANCH}")"
expect "edit: no role refused"               400 'role'     "$(call update-staff-user "$OWNER_TOKEN" "${edit/\"role\":\"Manager\",/}")"
expect "edit: bad permissions refused"       400 'permissions' "$(call update-staff-user "$OWNER_TOKEN" "${edit/\[\"void_sales\"\]/\"all\"}")"
same   "edit: refusals changed nothing"      "Manager|$A_BRANCH" "$(sql "select role, branch_id from profiles where user_id = '$CASHIER'")"

[ ! -e "$tmp/failed" ]
