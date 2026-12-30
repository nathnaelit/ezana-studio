-- Ezana Labs Studio: contributor isolation test (safe to run on the live project).
-- Everything happens inside one DO block that ALWAYS ends by raising an exception,
-- so Postgres rolls back every row it created. The report is the error message.
do $$
declare
  ua uuid := '00000000-0000-4000-8000-0000000000aa';
  ub uuid := '00000000-0000-4000-8000-0000000000bb';
  ea text := 'zz-test-a@example.invalid';
  eb text := 'zz-test-b@example.invalid';
  oid uuid := gen_random_uuid();
  n int; ok boolean; rep text := ''; pass int := 0; fail int := 0;
begin
  -- setup as postgres -------------------------------------------------------------
  insert into members(email, full_name, roles, paperwork_ok) values
    (ea, 'Test A', '{reader,translator}', true),
    (eb, 'Test B', '{reader,translator}', false);
  insert into assignments values (ea, 'zz_test_A'), (eb, 'zz_test_B');
  insert into items(id, kind, set_name, payload) values
    ('zz-ia', 'translate', 'zz_test_A', '{"en":"a"}'),
    ('zz-ib', 'translate', 'zz_test_B', '{"en":"b"}'),
    ('zz-ia2','translate', 'zz_test_A', '{"en":"a2"}');
  insert into takes(item_id, email, path) values ('zz-ia', ea, ua||'/zz-ia.wav'), ('zz-ib', eb, ub||'/zz-ib.wav');
  insert into answers(item_id, email, value) values ('zz-ia', ea, '{"am":"x"}'), ('zz-ib', eb, '{"am":"y"}');
  insert into consents(email, kind, text) values (ea, 'test', 'a'), (eb, 'test', 'b');
  update members set code = 'ZZ-A' where email = ea;
  update members set code = 'ZZ-B' where email = eb;
  insert into items(id, kind, set_name, payload) values ('zz-ic', 'check', 'zz_test_A', '{"en":"c","am":"c","by_code":"ZZ-A"}');
  begin update members set roles = '{reader,translator,checker}' where email = eb; ok := false; exception when others then ok := sqlerrm like '%checker role%'; end;
  rep := rep || format(E'\n%s A Starter (level 1) cannot be given the checker role', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  insert into gold(item_id, kind, reference, mt_typical) values ('zz-ia', 'trap', 'secret answer', 'machine answer');
  insert into orders(id, name, email, service, consent) values (oid, 'ZZ Test', 'zz@example.invalid', 'test', true);
  begin
    insert into storage.objects(bucket_id, name) values ('takes', ua||'/zz-ia.wav'), ('takes', ub||'/zz-ib.wav'),
      ('orders', oid||'/zz.pdf');
  exception when others then rep := rep || E'\n(note: could not seed storage rows: ' || sqlerrm || ')';
  end;

  -- act as contributor A ------------------------------------------------------------
  perform set_config('request.jwt.claims', json_build_object('sub', ua, 'email', ea, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ua::text, true);
  execute 'set local role authenticated';

  select count(*) into n from members;                 ok := n = 1;  rep := rep || format(E'\n%s A sees only own member row (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from members where email = eb; ok := n = 0; rep := rep || format(E'\n%s A cannot see B in members (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from assignments where email <> ea; ok := n = 0; rep := rep || format(E'\n%s A cannot see others'' assignments (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from items where set_name like 'zz_test_%'; ok := n = 3; rep := rep || format(E'\n%s A sees only items in own set (%s of 4)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from items where set_name not like 'zz_test_%'; ok := n = 0; rep := rep || format(E'\n%s A sees no real items (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from takes where email <> ea; ok := n = 0;   rep := rep || format(E'\n%s A cannot see others'' recordings (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from answers where email <> ea; ok := n = 0; rep := rep || format(E'\n%s A cannot see others'' translations (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from consents where email <> ea; ok := n = 0; rep := rep || format(E'\n%s A cannot see others'' consents (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin select count(*) into n from orders; ok := n = 0; exception when others then ok := true; n := -1; end;
  rep := rep || format(E'\n%s A cannot see customer orders (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin select count(*) into n from storage.objects where bucket_id = 'takes' and name like ub||'%'; ok := n = 0; exception when others then ok := true; n := -1; end;
  rep := rep || format(E'\n%s A cannot see B''s recording files (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin select count(*) into n from storage.objects where bucket_id = 'orders'; ok := n = 0; exception when others then ok := true; n := -1; end;
  rep := rep || format(E'\n%s A cannot see customer document files (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;

  -- writes A must NOT be able to do
  begin insert into answers(item_id, email, value) values ('zz-ib', ea, '{}'); ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot answer an item not assigned to A', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin insert into answers(item_id, email, value) values ('zz-ia2', eb, '{}'); ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot save work under B''s name', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin update answers set status = 'ok' where item_id = 'zz-ia' and email = ea; ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot approve own work (status ok)', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  update answers set value = '{"am":"hacked"}' where email = eb; get diagnostics n = row_count; ok := n = 0;
  rep := rep || format(E'\n%s A cannot change B''s work (%s rows)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  delete from answers where email = ea; get diagnostics n = row_count; ok := n = 0;
  rep := rep || format(E'\n%s A cannot delete work (only owner) (%s rows)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin update members set paperwork_ok = true, roles = '{owner}' where email = ea; get diagnostics n = row_count; ok := n = 0; exception when others then ok := true; n := -1; end;
  rep := rep || format(E'\n%s A cannot make self owner / tick own paperwork (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin insert into members(email, roles) values ('zz-evil@example.invalid', '{owner}'); ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot invite people', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin update rates set usd = 99 where kind = 'read'; get diagnostics n = row_count; ok := n = 0; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot change pay rates', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin update orders set status = 'paid'; get diagnostics n = row_count; ok := n = 0; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot change customer orders', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  -- a write A SHOULD be able to do (proves the test isn't just blocking everything)
  begin insert into answers(item_id, email, value) values ('zz-ia2', ea, '{"am":"ok"}'); ok := true; exception when others then ok := false; rep := rep || ' ['||sqlerrm||']'; end;
  rep := rep || format(E'\n%s A CAN save own work on own assigned item', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  -- anti-AI checks (schema 11): hidden answers, flags and clearance stay out of A's reach
  begin select count(*) into n from gold; ok := n = 0; exception when others then ok := true; n := -1; end;
  rep := rep || format(E'\n%s A cannot see known-answer / trap sentences (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  update answers set flags = '{"cleared":true}', reviewed_at = now(), value = '{"am":"ok2"}' where item_id = 'zz-ia2' and email = ea;
  select count(*) into n from answers where item_id = 'zz-ia2' and email = ea and flags = '{}'::jsonb and reviewed_at is null; ok := n = 1;
  rep := rep || format(E'\n%s A cannot set own quality flags or review date (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin update members set export_ok = true where email = ea; get diagnostics n = row_count; ok := n = 0; exception when others then ok := true; end;
  rep := rep || format(E'\n%s A cannot clear own work for datasets', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;

  -- act as contributor B (no paperwork on file) --------------------------------------
  update members set pay_level = 3 where email = ea; get diagnostics n = row_count;
  select pay_level into ok from (select pay_level = 1 as pay_level from members where email = ea) q;
  ok := ok and n = 0;
  rep := rep || format(E'\n%s A cannot raise their own pay level (%s rows)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin insert into answers(item_id, email, value) values ('zz-ic', ea, '{"verdict":"ok"}'); ok := false; exception when others then ok := sqlerrm like '%own translation%'; end;
  rep := rep || format(E'\n%s A cannot check their own translation', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;

  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', ub, 'email', eb, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ub::text, true);
  execute 'set local role authenticated';
  begin insert into answers(item_id, email, value) values ('zz-ib', eb, '{}'); ok := false;
  exception when others then ok := true; end;
  -- zz-ib already has B's row from setup, so use update instead as the real check:
  update answers set value = '{"am":"paid work"}' where item_id = 'zz-ib' and email = eb; get diagnostics n = row_count;
  ok := ok and n = 0;
  rep := rep || format(E'\n%s B (no agreement/tax form on file) cannot save paid work (%s rows)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;
  select count(*) into n from takes where email = ea; ok := n = 0;
  rep := rep || format(E'\n%s B cannot see A''s recordings (%s)', case when ok then 'PASS' else 'FAIL' end, n); if ok then pass:=pass+1; else fail:=fail+1; end if;

  -- act as the public (anon) ---------------------------------------------------------
  execute 'reset role';
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role anon';
  begin select count(*) into n from members; ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s Public cannot read the team list', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin select count(*) into n from answers; ok := false; exception when others then ok := true; end;
  rep := rep || format(E'\n%s Public cannot read translations', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;
  begin select count(*) into n from orders; ok := n = 0; exception when others then ok := true; end;
  rep := rep || format(E'\n%s Public cannot read orders', case when ok then 'PASS' else 'FAIL' end); if ok then pass:=pass+1; else fail:=fail+1; end if;

  execute 'reset role';
  raise exception E'ISOLATION TEST — % passed, % failed (all test rows rolled back)%', pass, fail, rep;
end $$;
