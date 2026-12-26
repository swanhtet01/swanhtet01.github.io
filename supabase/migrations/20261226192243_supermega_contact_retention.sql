-- Contact enquiries are terminal once closed. Their personal fields are erased
-- after 30 days by an explicitly scheduled invocation of the private function.
-- This migration deliberately does not enable the public Contact form or job.

create schema if not exists app_private;

alter table public.supermega_leads
  add column contact_closed_at timestamptz,
  add column contact_redacted_at timestamptz;

alter table public.supermega_leads
  add constraint supermega_leads_contact_redaction_order_ck
  check (contact_redacted_at is null or
    (contact_closed_at is not null and contact_redacted_at >= contact_closed_at)),
  add constraint supermega_leads_contact_redacted_clean_ck
  check (contact_redacted_at is null or (
    name is null and email is null and company is null and workflow is null
    and goal is null
    and data is null and team is null and task_id is null
    and requested_package is null and source_url is null and page_path is null
    and referrer is null and utm_source is null and utm_medium is null
    and utm_campaign is null and utm_content is null and utm_term is null
    and lead_score is null and owner is null and next_step is null
    and raw = '{}'::jsonb and status = 'redacted' and lead_stage = 'redacted'
  ));

create index supermega_leads_contact_retention_due_idx
  on public.supermega_leads (contact_closed_at)
  where source = 'supermega.dev'
    and contact_closed_at is not null and contact_redacted_at is null;

create table app_private.supermega_contact_redaction_runs (
  run_id bigint generated always as identity primary key,
  ran_at timestamptz not null default pg_catalog.clock_timestamp(),
  cutoff_at timestamptz not null,
  redacted_count bigint not null check (redacted_count >= 0)
);
revoke all on table app_private.supermega_contact_redaction_runs
  from public, anon, authenticated, service_role;
revoke all on sequence app_private.supermega_contact_redaction_runs_run_id_seq
  from public, anon, authenticated, service_role;

create function app_private.supermega_contact_redaction_audit_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'contact_redaction_audit_immutable';
end;
$$;
revoke all on function app_private.supermega_contact_redaction_audit_lock()
  from public, anon, authenticated, service_role;
create trigger supermega_contact_redaction_audit_lock
before update or delete on app_private.supermega_contact_redaction_runs
for each row execute function app_private.supermega_contact_redaction_audit_lock();
create trigger supermega_contact_redaction_audit_truncate_lock
before truncate on app_private.supermega_contact_redaction_runs
for each statement execute function app_private.supermega_contact_redaction_audit_lock();

create function app_private.supermega_contact_retention_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.contact_redacted_at is not null and new is distinct from old then
    raise exception 'contact_redacted_record_immutable';
  end if;
  if old.contact_closed_at is not null then
    if new.contact_closed_at is distinct from old.contact_closed_at then
      raise exception 'contact_closure_immutable';
    end if;
    if new.contact_redacted_at is null and new is distinct from old then
      raise exception 'contact_closed_record_immutable';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function app_private.supermega_contact_retention_lock()
  from public, anon, authenticated, service_role;

create trigger supermega_contact_retention_lock
before update on public.supermega_leads
for each row execute function app_private.supermega_contact_retention_lock();

-- Only the server-side service role may close a website-origin enquiry.
-- The function returns no personal fields and is safe to replay.
create function public.close_supermega_contact_enquiry(p_lead_id text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_updated integer;
begin
  if p_lead_id is null or p_lead_id !~ '^LEAD-[0-9A-F]{16}$' then
    return false;
  end if;
  update public.supermega_leads
  set contact_closed_at = pg_catalog.clock_timestamp(),
      status = 'closed', lead_stage = 'closed'
  where lead_id = p_lead_id and source = 'supermega.dev'
    and contact_closed_at is null and contact_redacted_at is null;
  get diagnostics v_updated = row_count;
  if v_updated = 1 then return true; end if;
  return exists (
    select 1 from public.supermega_leads
    where lead_id = p_lead_id and source = 'supermega.dev'
      and contact_closed_at is not null
  );
end;
$$;
revoke all on function public.close_supermega_contact_enquiry(text)
  from public, anon, authenticated;
grant execute on function public.close_supermega_contact_enquiry(text) to service_role;

-- Schedule this function hourly only after independent migration review and
-- an operator-owned closure workflow exist. It records counts, never lead data.
create function app_private.redact_closed_supermega_contact_enquiries()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cutoff timestamptz := pg_catalog.transaction_timestamp() - interval '720 hours';
  v_redacted bigint;
begin
  update public.supermega_leads
  set name = null, email = null, company = null, workflow = null, goal = null,
      data = null, team = null, task_id = null, requested_package = null,
      source_url = null, page_path = null, referrer = null,
      utm_source = null, utm_medium = null, utm_campaign = null,
      utm_content = null, utm_term = null, lead_score = null,
      owner = null, next_step = null, raw = '{}'::jsonb,
      status = 'redacted', lead_stage = 'redacted',
      contact_redacted_at = pg_catalog.clock_timestamp()
  where source = 'supermega.dev'
    and contact_closed_at <= v_cutoff and contact_redacted_at is null;
  get diagnostics v_redacted = row_count;
  insert into app_private.supermega_contact_redaction_runs
    (cutoff_at, redacted_count) values (v_cutoff, v_redacted);
  return v_redacted;
end;
$$;
revoke all on function app_private.redact_closed_supermega_contact_enquiries()
  from public, anon, authenticated, service_role;
