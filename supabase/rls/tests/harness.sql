\c t5
create schema test;
create table test.results(name text, ok boolean, detail text);
-- run stmt as role/uid; expect=null -> must succeed; else error message must contain expect
create function test.run(nm text, uid uuid, rl text, stmt text, expect text) returns void language plpgsql as $$
declare msg text; begin
  begin
    execute format('set local role %I', rl);
    perform set_config('request.jwt.claim.sub', coalesce(uid::text,''), true);
    execute stmt;
    reset role;
    insert into test.results values (nm, expect is null, case when expect is null then 'ok' else 'expected error "'||expect||'" but succeeded' end);
  exception when others then
    get stacked diagnostics msg = message_text;
    insert into test.results values (nm, expect is not null and position(expect in msg) > 0, msg);
  end;
end $$;
create function test.val(nm text, q text, want text) returns void language plpgsql as $$
declare got text; begin execute q into got;
  insert into test.results values (nm, got is not distinct from want, 'got '||coalesce(got,'NULL')||', want '||coalesce(want,'NULL')); end $$;
