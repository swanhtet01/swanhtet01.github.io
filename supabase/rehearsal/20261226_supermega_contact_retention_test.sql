-- Run only after the migration, against a disposable, data-less database.
-- This transaction exercises the real closure/redaction functions and rolls back.
\set ON_ERROR_STOP on
begin;
do $test$
declare
  v_new text := 'LEAD-' || upper(substr(md5(random()::text), 1, 16));
  v_old text := 'LEAD-' || upper(substr(md5(random()::text), 1, 16));
  v_recent text := 'LEAD-' || upper(substr(md5(random()::text), 1, 16));
  v_wrong text := 'LEAD-' || upper(substr(md5(random()::text), 1, 16));
  v_role text := 'LEAD-' || upper(substr(md5(random()::text), 1, 16));
  v_count bigint;
  v_rejected boolean;
  v_audit_before integer;
  v_max_run_before bigint;
begin
  select count(*), coalesce(max(run_id), 0) into v_audit_before, v_max_run_before
    from app_private.supermega_contact_redaction_runs;
  if exists (select 1 from public.supermega_leads) then
    raise exception 'contact_retention_rehearsal_requires_empty_leads_table';
  end if;
  if pg_catalog.has_function_privilege('anon',
       'public.close_supermega_contact_enquiry(text)', 'EXECUTE')
    or pg_catalog.has_function_privilege('authenticated',
       'public.close_supermega_contact_enquiry(text)', 'EXECUTE')
    or not pg_catalog.has_function_privilege('service_role',
       'public.close_supermega_contact_enquiry(text)', 'EXECUTE')
    or pg_catalog.has_function_privilege('service_role',
       'app_private.redact_closed_supermega_contact_enquiries()', 'EXECUTE') then
    raise exception 'contact_retention_function_grant_invalid';
  end if;

  insert into public.supermega_leads
    (lead_id, source, page_path, name, email, goal, raw, status, lead_stage,
     contact_closed_at)
  values
    (v_new, 'supermega.dev', '/contact/', 'Synthetic new',
      'new@example.invalid', 'synthetic', '{"email":"new@example.invalid"}', 'new', 'new', null),
    (v_wrong, 'other-source', '/contact/', 'Synthetic wrong',
      'wrong@example.invalid', 'synthetic', '{"email":"wrong@example.invalid"}',
      'closed', 'closed', now() - interval '31 days');
  insert into public.supermega_leads
    (lead_id, source, name, email, raw, status, lead_stage)
  values
    (v_role, 'supermega.dev', 'Synthetic service role',
      'role@example.invalid', '{"email":"role@example.invalid"}', 'new', 'new');
  perform pg_catalog.set_config('supermega.rehearsal_role_id', v_role, true);
  if not public.close_supermega_contact_enquiry(v_new)
    or not public.close_supermega_contact_enquiry(v_new)
    or public.close_supermega_contact_enquiry(v_wrong) then
    raise exception 'contact_closure_scope_or_replay_failed';
  end if;
  if not exists (select 1 from public.supermega_leads
    where lead_id = v_new and status = 'closed' and contact_closed_at is not null) then
    raise exception 'contact_closure_not_persisted';
  end if;
  v_rejected := false;
  begin
    update public.supermega_leads set contact_closed_at = now()
    where lead_id = v_new;
  exception when raise_exception then
    if sqlerrm <> 'contact_closure_immutable' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'contact_closure_timestamp_mutable'; end if;

  insert into public.supermega_leads
    (lead_id, source, page_path, name, email, company, workflow,
     requested_package, goal, data, team, task_id, source_url, referrer,
     utm_source, utm_medium, utm_campaign, utm_content, utm_term,
     lead_score, owner, next_step, raw, status, lead_stage, contact_closed_at)
  values
    (v_old, 'supermega.dev', '/my/contact/', 'Synthetic old',
     'old@example.invalid', 'Fictional', 'Legacy free text: old@example.invalid',
     'synthetic', 'synthetic', 'synthetic', 'synthetic', 'synthetic',
     'https://supermega.dev/my/contact/', 'synthetic',
     'synthetic', 'synthetic', 'synthetic', 'synthetic', 'synthetic',
     5, 'synthetic', 'synthetic', '{"email":"old@example.invalid"}',
     'closed', 'closed', now() - interval '31 days'),
    (v_recent, 'supermega.dev', '/contact/', 'Synthetic recent',
     'recent@example.invalid', 'Fictional', 'synthetic',
     'synthetic', 'synthetic', 'synthetic', 'synthetic', 'synthetic',
     'https://supermega.dev/contact/', 'synthetic',
     'synthetic', 'synthetic', 'synthetic', 'synthetic', 'synthetic',
     5, 'synthetic', 'synthetic', '{"email":"recent@example.invalid"}',
     'closed', 'closed', now() - interval '29 days');

  v_count := app_private.redact_closed_supermega_contact_enquiries();
  if v_count <> 1 then raise exception 'contact_redaction_due_count_wrong'; end if;
  if not exists (select 1 from public.supermega_leads
    where lead_id = v_old and name is null and email is null and company is null
      and workflow is null and requested_package is null and goal is null
      and data is null and team is null and task_id is null
      and source_url is null and page_path is null and referrer is null
      and utm_source is null and utm_medium is null and utm_campaign is null
      and utm_content is null and utm_term is null and lead_score is null
      and owner is null and next_step is null and raw = '{}'::jsonb
      and status = 'redacted' and contact_redacted_at is not null) then
    raise exception 'contact_redaction_incomplete';
  end if;
  if not exists (select 1 from public.supermega_leads
    where lead_id = v_recent and email = 'recent@example.invalid'
      and contact_redacted_at is null) then
    raise exception 'contact_recent_record_redacted_early';
  end if;
  if not exists (select 1 from public.supermega_leads
    where lead_id = v_wrong and email = 'wrong@example.invalid'
      and contact_redacted_at is null) then
    raise exception 'contact_other_source_redacted';
  end if;
  if not public.close_supermega_contact_enquiry(v_old)
    or app_private.redact_closed_supermega_contact_enquiries() <> 0 then
    raise exception 'contact_redaction_replay_failed';
  end if;

  v_rejected := false;
  begin
    update public.supermega_leads set email = 'restored@example.invalid'
    where lead_id = v_old;
  exception when raise_exception then
    if sqlerrm <> 'contact_redacted_record_immutable' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'contact_redacted_record_rehydrated'; end if;

  if (select count(*) from app_private.supermega_contact_redaction_runs) <> v_audit_before + 2
    or (select sum(redacted_count) from app_private.supermega_contact_redaction_runs
        where run_id > v_max_run_before) <> 1 then
    raise exception 'contact_retention_audit_count_wrong';
  end if;
  v_rejected := false;
  begin
    update app_private.supermega_contact_redaction_runs
    set redacted_count = 99 where run_id > v_max_run_before;
  exception when raise_exception then
    if sqlerrm <> 'contact_redaction_audit_immutable' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'contact_redaction_audit_update_allowed'; end if;
  v_rejected := false;
  begin
    delete from app_private.supermega_contact_redaction_runs
    where run_id > v_max_run_before;
  exception when raise_exception then
    if sqlerrm <> 'contact_redaction_audit_immutable' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'contact_redaction_audit_delete_allowed'; end if;
  v_rejected := false;
  begin
    truncate app_private.supermega_contact_redaction_runs;
  exception when raise_exception then
    if sqlerrm <> 'contact_redaction_audit_immutable' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'contact_redaction_audit_truncate_allowed'; end if;
end;
$test$;

-- Invoke the real close function as the service role, then prove both public
-- application roles cannot invoke it. Keep this inside the rollback transaction.
set local role service_role;
do $test_role$
declare
  v_id text;
begin
  v_id := pg_catalog.current_setting('supermega.rehearsal_role_id', true);
  if v_id is null or v_id !~ '^LEAD-[0-9A-F]{16}$'
    or not public.close_supermega_contact_enquiry(v_id) then
    raise exception 'contact_service_role_close_failed';
  end if;
  if not exists (select 1 from public.supermega_leads
    where lead_id = v_id and status = 'closed' and contact_closed_at is not null) then
    raise exception 'contact_service_role_close_not_persisted';
  end if;
end;
$test_role$;
reset role;

set local role anon;
do $test_anon$
declare v_denied boolean := false;
begin
  begin
    perform public.close_supermega_contact_enquiry('LEAD-0000000000000000');
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'contact_anon_close_allowed'; end if;
end;
$test_anon$;
reset role;

set local role authenticated;
do $test_authenticated$
declare v_denied boolean := false;
begin
  begin
    perform public.close_supermega_contact_enquiry('LEAD-0000000000000000');
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'contact_authenticated_close_allowed'; end if;
end;
$test_authenticated$;
reset role;
rollback;
