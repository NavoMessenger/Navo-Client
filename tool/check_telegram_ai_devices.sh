#!/usr/bin/env bash
# Test only against a disposable local, Unix-socket-only database.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d /tmp/navo-ai-test.XXXXXXXX)"
trap 'pg_ctl -D "$tmp/db" -m immediate -w stop >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
initdb --auth=trust -E UTF8 --locale=C -D "$tmp/db" >/dev/null
pg_ctl -D "$tmp/db" -o "-k $tmp -c listen_addresses=''" -l "$tmp/log" -w start >/dev/null
db=(psql -X -v ON_ERROR_STOP=1 -h "$tmp" -d postgres -qAt)
"${db[@]}" <<'SQL'
create role anon;
create role authenticated;
create role service_role bypassrls;
create table public.devices(id uuid primary key,status text,secret_hash text,last_seen_at timestamptz);
grant select on public.devices to service_role;
insert into public.devices(id,status,secret_hash) select ('00000000-0000-0000-0000-00000000000'||n)::uuid,'active',encode(sha256(convert_to('fixture','UTF8')),'hex') from generate_series(1,2)n;
SQL
sed -n '/^create or replace function public.verify_device()/,/^end \$\$;/p' backend/supabase/migrations/0012_security_layers.sql | "${db[@]}"
"${db[@]}" -f backend/supabase/migrations/20261228034523_telegram_ai_devices.sql
invoke(){
 local device="$1" op="$2" event="$3" version="$4"
 "${db[@]}" <<SQL
set role service_role;
set request.headers='{"x-device-id":"00000000-0000-0000-0000-00000000000$device","x-device-secret":"fixture"}';
select public.navo_telegram_ai(11,'$op',repeat('c',64),repeat('$event',64),'${5:-reply}',$version)->>'ok';
SQL
}
test "$(invoke 1 take a 0)" = true
test "$(invoke 1 claim a 1)" = false
test "$(invoke 1 claim d 0 fixed)" = false
test "$(invoke 1 claim d 1 fixed)" = true
test "$(invoke 1 send d 1 reply)" = false
test "$(invoke 1 send d 1 fixed)" = true
test "$(invoke 1 claim e 1 fixed)" = false
"${db[@]}" -c "insert into telegram_ai_grants values (11,repeat('c',64),'reply',now()+interval '5 min',null)"
test "$(invoke 2 claim a 1)" = false
invoke 1 claim a 1 >"$tmp/a" &
p1=$!
invoke 1 claim a 1 >"$tmp/b" &
p2=$!
wait "$p1" "$p2"
test "$(cat "$tmp/a" "$tmp/b"|sort|tr '\n' ' ')" = "false true "
test "$(invoke 2 take b 0)" = false
test "$(invoke 2 take b 1)" = true
test "$(invoke 1 send a 1)" = false
test "$(invoke 2 claim a 2)" = false
test "$(invoke 2 claim b 2)" = true
test "$(invoke 2 send b 2)" = true
test "$(invoke 2 send b 2)" = false
test "$(invoke 2 claim c 2)" = false
"${db[@]}" -c "update telegram_ai_events set claimed_at=now()-interval '1 minute' where submitted"
test "$(invoke 2 claim c 2)" = true
test "$(invoke 2 revoke c 2)" = true
test "$(invoke 2 send c 2)" = false
test "$(invoke 1 release b 2)" = false
test "$(invoke 2 release b 2)" = true
echo "PASS device contention, stale takeover, duplicate send, revocation, release"

"${db[@]}" -f backend/supabase/migrations/*_telegram_ai_self_consent.sql
"${db[@]}" <<'SQL'
set role service_role;
set request.headers='{"x-device-id":"00000000-0000-0000-0000-000000000001","x-device-secret":"fixture"}';
do $$
declare
 s text:=repeat('5',64);
 u text:=encode(sha256(convert_to(s||':22','UTF8')),'hex');
 a jsonb:=jsonb_build_object('revision','new','purposes',array['reply','summary']);
 q jsonb:=jsonb_build_object('purpose','reply','authors',array[u],'date',floor(extract(epoch from now()))::bigint+1,'event',repeat('7',64),'version',1);
 one jsonb; two jsonb;
begin
 assert not (public.navo_telegram_consent(21,s,'consent',q)->>'permitted')::boolean;
 assert (public.navo_telegram_ai(21,'take',null,null,null,0)->>'ok')::boolean;
 one:=public.navo_telegram_consent(21,s,'save_consent',a);
 assert (one->>'ok')::boolean;
 q:=q||jsonb_build_object('revision',one->>'revision');
 assert not (public.navo_telegram_consent(21,s,'reply_claim',q)->>'ok')::boolean;
 assert public.navo_telegram_consent(21,s,'consent',q)->'allowed'='{}'::jsonb;
 two:=public.navo_telegram_consent(22,s,'save_consent',a);
 assert (public.navo_telegram_consent(21,s,'consent',q)->'allowed')?u;
 assert not (public.navo_telegram_consent(21,repeat('e',64),'consent',q)->>'permitted')::boolean;
 assert not (public.navo_telegram_consent(21,s,'consent',q||'{"purpose":"briefing"}')->>'permitted')::boolean;
 assert (public.navo_telegram_consent(21,s,'reply_claim',q)->>'ok')::boolean;
 assert (public.navo_telegram_consent(21,s,'reply_validate',q)->>'ok')::boolean;
 assert not (public.navo_telegram_consent(21,s,'reply_claim',q)->>'ok')::boolean;
 assert (public.navo_telegram_consent(22,s,'save_consent',jsonb_build_object('revision',two->>'revision','purposes','[]'::jsonb))->>'ok')::boolean;
 assert not (public.navo_telegram_consent(21,s,'reply_send',q)->>'ok')::boolean;
 assert not (public.navo_telegram_consent(22,s,'save_consent',a)->>'ok')::boolean;
 assert not has_function_privilege('authenticated','public.navo_telegram_consent(bigint,text,text,jsonb)','execute');
end $$;
SQL
echo 'PASS individual consent, purpose and chat isolation, withdrawal during generation, stale opt-in'

"${db[@]}" -f backend/supabase/migrations/*_telegram_ai_device_replies.sql
# Neither peer has to create a row for this protocol.
test "$(invoke 1 take d 3)" = true
test "$(invoke 2 claim e 4 chat_reply)" = false
test "$(invoke 1 claim e 4 chat_reply)" = true
test "$(invoke 1 claim e 4 chat_reply)" = false
test "$(invoke 1 send e 4 chat_reply)" = true
test "$(invoke 1 send e 4 chat_reply)" = false
test "$(invoke 1 claim f 4 chat_reply)" = false
"${db[@]}" -c "update telegram_ai_events set claimed_at=now()-interval '1 minute' where submitted"
test "$(invoke 1 claim f 4 chat_reply)" = true
test "$(invoke 2 take f 4)" = true
test "$(invoke 1 send f 4 chat_reply)" = false
test "$(invoke 2 send f 5 chat_reply)" = false
echo 'PASS device-only automatic replies, cooldown, duplicate and takeover protection'
