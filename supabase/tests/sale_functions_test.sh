#!/usr/bin/env bash
# manage-sale with real sign-ins, through the local gateway. Makes its own shop
# and removes it again, so it is safe on a database in use.
set -euo pipefail
cd "$(dirname "$0")/../.."

env_json=$(supabase status --env)
get() { python3 -c "import json,sys; print(json.loads(sys.argv[1])['$1'])" "$env_json"; }
API=$(get API_URL); ANON=$(get ANON_KEY); SERVICE=$(get SERVICE_ROLE_KEY); DB=$(get DB_URL)
case "$API" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "not local: $API"; exit 1;; esac
tmp=$(mktemp -d); PASSWORD=$(uuidgen); RUN=$$
# Another address tests a copy of the functions that isn't the running one.
FUNCTIONS=${FUNCTIONS_URL:-$API/functions/v1}
sql() { psql "$DB" -qAt -c "$1"; }

cleanup() {
  for t in credit_notes sale_approvals sale_payments sale_items sales stock products profiles branches; do
    sql "delete from $t where tenant_id in (select id from tenants where name = 'sale-$RUN')" || true
  done
  sql "delete from tenants where name = 'sale-$RUN'; delete from auth.users where email like 'sale-$RUN-%'" || true
  rm -rf "$tmp"
}
trap cleanup EXIT

call() { # call <function> <token> <json> → "<status> <body>"
  local code body; body=$(mktemp "$tmp/XXXXXX")
  for _ in 1 2 3; do # The local runtime can drop a request while it restarts a worker.
    code=$(curl -s --max-time 30 -o "$body" -w '%{http_code}' -X POST "$FUNCTIONS/$1" \
      -H "apikey: $ANON" -H 'Content-Type: application/json' -H "Authorization: Bearer $2" -d "$3")
    # Only when the function never ran: a refusal by it is a real answer.
    [ "$code" != 000 ] && ! grep -q BOOT_ERROR "$body" && break
  done
  printf '%s %s' "$code" "$(cat "$body")"
}
expect() { # expect <name> <status> <body-substring> <actual>
  if [[ "$4" == "$2 "*"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: $4"; touch "$tmp/failed"; fi
}
same() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: wanted '$2', got '$3'"; touch "$tmp/failed"; fi; }
sign_in() { # sign_in <who> → token, or nothing
  curl -s -X POST "$API/auth/v1/token?grant_type=password" -H "apikey: $ANON" -H 'Content-Type: application/json' \
    -d "{\"email\":\"sale-$RUN-$1@zynk.local\",\"password\":\"$PASSWORD\"}" |
    python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))'
}
person() { # person <who> <tenant> <role> → user id
  curl -s -o /dev/null -X POST "$API/auth/v1/admin/users" -H "apikey: $SERVICE" -H "Authorization: Bearer $SERVICE" \
    -H 'Content-Type: application/json' -d "{\"email\":\"sale-$RUN-$1@zynk.local\",\"password\":\"$PASSWORD\",\"email_confirm\":true}"
  sql "insert into profiles (user_id, tenant_id, role, display_name) select id, '$2', '$3', '$1'
    from auth.users where email = 'sale-$RUN-$1@zynk.local' returning user_id"
}

SHOP=$(sql "insert into tenants (name) values ('sale-$RUN') returning id")
BRANCH=$(sql "insert into branches (tenant_id, name) values ('$SHOP', 'Main') returning id")
TILE=$(sql "insert into products (tenant_id, name) values ('$SHOP', 'Tile') returning id")
sql "insert into stock (tenant_id, branch_id, product_id, quantity) values ('$SHOP', '$BRANCH', '$TILE', 100)"
OWNER=$(person owner "$SHOP" Owner); OWNER_TOKEN=$(sign_in owner)
APPROVER=$(person approver "$SHOP" Manager); APPROVER_TOKEN=$(sign_in approver)
REMOVER=$(person remover "$SHOP" Manager); REMOVER_TOKEN=$(sign_in remover)
sql "update profiles set permissions = '[\"approve_invoices\",\"void_sales\"]' where user_id = '$APPROVER';
     update profiles set permissions = '[\"delete_sales\"]' where user_id = '$REMOVER'"

held() { sql "select quantity from stock where product_id = '$TILE'"; }
invoice() { # invoice <status> → id of an unpaid invoice for 4 tiles, 100 in all
  local id; id=$(sql "insert into sales (tenant_id, branch_id, invoice_number, sale_type, status, subtotal, grand_total, amount_paid, payment_status, fulfillment_status)
    values ('$SHOP', '$BRANCH', 'S-' || gen_random_uuid(), 'invoice', '$1', 100, 100, 0, 'unpaid', 'unfulfilled') returning id")
  sql "insert into sale_items (sale_id, tenant_id, product_id, product_name, quantity, unit_price, total) values ('$id', '$SHOP', '$TILE', 'Tile', 4, 25, 100)"
  echo "$id"
}
act() { # act <token> <action> <sale> [more json]
  call manage-sale "$1" "{\"action\":\"$2\",\"sale_id\":\"$3\"${4:+,$4}}"
}
pay() { act "$1" record_payment "$2" "\"payment_id\":\"$(uuidgen | tr A-Z a-z)\",\"amount\":$3,\"payment_method\":\"cash\",\"reference_number\":\"R\""; }

S=$(invoice approved)
expect "pay: a deposit is taken"             200 'partially_paid' "$(pay "$OWNER_TOKEN" "$S" 40)"
act "$OWNER_TOKEN" fulfill_sale "$S" > /dev/null # Paying may have released it already.
same   "release: the goods leave once"       "96"           "$(held)"

# ── Payments come off first ──
row() { sql "select status, amount_paid::int, payment_status, coalesce(notes, ''), (select count(*) from sale_payments where sale_id = s.id),
  (select count(*) from sale_items where sale_id = s.id) from sales s where id = '$1'"; }
expect "void: refused while paid"            500 'payment'  "$(act "$OWNER_TOKEN" void_sale "$S" '"reason":"Wrong"')"
expect "delete: refused while paid"          500 'payment'  "$(act "$OWNER_TOKEN" delete_sale "$S")"
same   "void, delete: nothing changed"       "approved|40|partially_paid||1|1" "$(row "$S")"
same   "void, delete: no stock moved"        "96"           "$(held)"
W=$(invoice pending_approval); sql "update sales set notes = 'Deliver at 5' where id = '$W'"
pay "$OWNER_TOKEN" "$W" 40 > /dev/null; HELD=$(held)
expect "reject: refused while paid"          500 'payment'  "$(act "$APPROVER_TOKEN" reject_sale "$W" '"reason":"Wrong price"')"
same   "reject: nothing changed"             "pending_approval|40|partially_paid|Deliver at 5|1|1" "$(row "$W")"
P1=$(sql "select id from sale_payments where sale_id = '$S'"); P2=$(sql "select id from sale_payments where sale_id = '$W'")
expect "payment: approving isn't enough"     403 'delete_sales' "$(act "$APPROVER_TOKEN" delete_payment "$S" "\"payment_id\":\"$P1\"")"
expect "delete: approving isn't enough"      403 'delete_sales' "$(act "$APPROVER_TOKEN" delete_sale "$S")"
expect "payment: removed by Delete Sales"    200 'unpaid'   "$(act "$REMOVER_TOKEN" delete_payment "$S" "\"payment_id\":\"$P1\"")"
expect "void: after the payment is off"      200 'voided'   "$(act "$APPROVER_TOKEN" void_sale "$S" '"reason":"Wrong customer"')"
same   "void: the goods are back, once"      "$((HELD + 4))" "$(held)"
expect "void: a second time refused"         500 'void'     "$(act "$APPROVER_TOKEN" void_sale "$S" '"reason":"Again"')"
same   "void: still once"                    "$((HELD + 4))" "$(held)"
act "$REMOVER_TOKEN" delete_payment "$W" "\"payment_id\":\"$P2\"" > /dev/null
expect "reject: after the payment is off"    200 'rejected' "$(act "$APPROVER_TOKEN" reject_sale "$W" '"reason":"Wrong price"')"
same   "reject: the notes are kept"          "Deliver at 5" "$(sql "select notes from sales where id = '$W'")"
same   "reject: the reason is kept"          "Wrong price"  "$(sql "select notes from sale_approvals where sale_id = '$W' and decision = 'rejected'")"

# ── Unapproving keeps the payments ──
HELD=$(held); U=$(invoice approved); pay "$OWNER_TOKEN" "$U" 40 > /dev/null; act "$OWNER_TOKEN" fulfill_sale "$U" > /dev/null
act "$OWNER_TOKEN" unapprove_sale "$U" > "$tmp/one" & act "$APPROVER_TOKEN" unapprove_sale "$U" > "$tmp/two" & wait
same   "unapprove: two at once, one works"   "1"            "$(grep -l '^200' "$tmp/one" "$tmp/two" | wc -l | tr -d ' ')"
same   "unapprove: the goods are back, once" "$HELD"        "$(held)"
same   "unapprove: the payment stays"        "pending_approval|40|partially_paid||1|1" "$(row "$U")"

# ── An invoice with a credit note stays whole ──
note() { sql "insert into credit_notes (tenant_id, branch_id, credit_number, reason, total, status, original_sale_id, applied_to_sale_id)
  values ('$SHOP', '$BRANCH', 'CN-' || gen_random_uuid(), 'Broken', 25, '$1', '$2', $3)"; }
C=$(invoice approved); act "$OWNER_TOKEN" fulfill_sale "$C" > /dev/null; note pending_approval "$C" null
D=$(invoice approved); act "$OWNER_TOKEN" fulfill_sale "$D" > /dev/null; note applied "$C" "'$D'"; HELD=$(held)
expect "delete: refused with a credit note"  500 'credit note' "$(act "$REMOVER_TOKEN" delete_sale "$C")"
expect "delete: refused where one was used"  500 'credit note' "$(act "$REMOVER_TOKEN" delete_sale "$D")"
same   "delete: both keep their items"       "approved|0|unpaid||0|1 approved|0|unpaid||0|1" "$(row "$C") $(row "$D")"
same   "delete: no stock moved for either"   "$HELD"        "$(held)"
E=$(invoice approved); act "$OWNER_TOKEN" fulfill_sale "$E" > /dev/null
expect "delete: works with no credit note"   200 'deleted_sale_id' "$(act "$REMOVER_TOKEN" delete_sale "$E")"
same   "delete: the goods are back"          "$HELD"        "$(held)"

# ── Returned goods go back in stock once ──
returned() { # returned <sale> → id of a waiting credit note for 1 of its tiles
  local id; id=$(sql "insert into credit_notes (tenant_id, branch_id, credit_number, reason, total, status, original_sale_id, restock_items)
    values ('$SHOP', '$BRANCH', 'CN-' || gen_random_uuid(), 'Not needed', 25, 'pending_approval', '$1', true) returning id")
  sql "insert into credit_note_items (credit_note_id, tenant_id, product_id, product_name, quantity, unit_price, total)
    values ('$id', '$SHOP', '$TILE', 'Tile', 1, 25, 25)"
  echo "$id"
}
HELD=$(held)
R=$(invoice approved); act "$OWNER_TOKEN" fulfill_sale "$R" > /dev/null; N=$(returned "$R")
expect "return: approved"                    200 'approved' "$(act "$OWNER_TOKEN" approve_credit_note "$R" "\"credit_note_id\":\"$N\"")"
same   "return: 1 of the 4 is back"          "$((HELD - 3))" "$(held)"
expect "void: refused after a return"        500 "credit note, so it can't be voided" "$(act "$OWNER_TOKEN" void_sale "$R" '"reason":"Wrong"')"
expect "unapprove: refused after a return"   500 "credit note, so it can't be changed" "$(act "$OWNER_TOKEN" unapprove_sale "$R")"
same   "return: the invoice is as it was"    "approved|0|unpaid||0|1" "$(row "$R")"
same   "return: no stock moved"              "$((HELD - 3))" "$(held)"
V=$(invoice approved); act "$OWNER_TOKEN" fulfill_sale "$V" > /dev/null; N=$(returned "$V"); HELD=$(held)
expect "void: a waiting credit note is fine" 200 'voided'   "$(act "$OWNER_TOKEN" void_sale "$V" '"reason":"Wrong"')"
expect "return: refused once voided"         500 'released' "$(act "$OWNER_TOKEN" approve_credit_note "$V" "\"credit_note_id\":\"$N\"")"
same   "return: the 4 are back, once"        "$((HELD + 4))" "$(held)"

# ── Two people at the same moment ──
sql "update stock set quantity = 100 where product_id = '$TILE'"
both() { # both <action> <token> <token> <sale> [more json]
  act "$2" "$1" "$4" "${5:-}" > "$tmp/one" & act "$3" "$1" "$4" "${5:-}" > "$tmp/two" & wait
}
out() { # out <status> → id of an unpaid invoice whose 4 tiles have left
  local id; id=$(invoice "$1"); sql "update sales set fulfillment_status = 'fulfilled' where id = '$id'"; echo "$id"
}
standing() { sql "select status || ' ' || approval_count || ' ' || (select count(*) from sale_approvals where sale_id = s.id) from sales s where id = '$1'"; }
stuck=0
for _ in 1 2 3 4 5; do
  I=$(invoice pending_approval); both approve_sale "$OWNER_TOKEN" "$APPROVER_TOKEN" "$I"
  [ "$(standing "$I")" = "approved 2 2" ] || stuck=$((stuck + 1))
done
same   "approve: two at once always finish it" "0" "$stuck"
I=$(invoice pending_approval)
expect "approve: one isn't enough"           200 '"pending_approval"' "$(act "$OWNER_TOKEN" approve_sale "$I")"
expect "approve: nor twice by the Owner"     500 'already approved' "$(act "$OWNER_TOKEN" approve_sale "$I")"
expect "approve: staff finish it"            200 '"approved"' "$(act "$APPROVER_TOKEN" approve_sale "$I")"
I=$(out approved); both void_sale "$OWNER_TOKEN" "$APPROVER_TOKEN" "$I" '"reason":"Wrong"'
same   "void: two at once, one works"        "1"   "$(grep -l '^200' "$tmp/one" "$tmp/two" | wc -l | tr -d ' ')"
same   "void: two at once, goods back once"  "104" "$(held)"
I=$(out pending_approval); both reject_sale "$OWNER_TOKEN" "$APPROVER_TOKEN" "$I" '"reason":"Wrong"'
same   "reject: two at once, goods back once" "108" "$(held)"
I=$(out approved); both delete_sale "$OWNER_TOKEN" "$REMOVER_TOKEN" "$I"
same   "delete: two at once, goods back once" "112" "$(held)"

# ── Rejecting something that was partly dealt with ──
I=$(out pending_approval); K=$(returned "$I"); sql "update credit_notes set status = 'approved' where id = '$K'"
for _ in 1 2; do expect "reject: refused with a credit note" 500 "can't be rejected" "$(act "$APPROVER_TOKEN" reject_sale "$I" '"reason":"Wrong"')"; done
same   "reject: refused, so nothing moved"   "112 pending_approval 0 0" "$(held) $(standing "$I")"
I=$(invoice pending_approval); act "$APPROVER_TOKEN" approve_sale "$I" > /dev/null
expect "reject: after approving it"          200 'rejected' "$(act "$APPROVER_TOKEN" reject_sale "$I" '"reason":"Wrong price"')"
same   "reject: one decision each"           "rejected 0 1" "$(standing "$I")"

[ ! -e "$tmp/failed" ]
