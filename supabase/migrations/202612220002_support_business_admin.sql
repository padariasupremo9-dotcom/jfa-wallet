begin;

create type public.staff_role as enum ('support', 'compliance', 'risk', 'operations');
create type public.support_status as enum ('open', 'in_review', 'waiting_for_customer', 'resolved', 'closed');
create type public.kyc_status as enum ('not_started', 'pending', 'under_review', 'verified', 'rejected');
create type public.risk_case_status as enum ('open', 'triage', 'escalated', 'resolved');

create table public.staff_roles (
  user_id uuid not null references auth.users(id) on delete restrict,
  role public.staff_role not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

create table public.support_tickets (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  category text not null check (category in ('account', 'transfer', 'security', 'other')),
  subject text not null check (char_length(btrim(subject)) between 4 and 120),
  message text not null check (char_length(btrim(message)) between 10 and 4000),
  transaction_id uuid references public.transactions(id) on delete restrict,
  status public.support_status not null default 'open',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index support_tickets_owner_created_idx on public.support_tickets (owner_user_id, created_at desc);
create index support_tickets_queue_idx on public.support_tickets (status, created_at) where status not in ('resolved', 'closed');

create table public.support_replies (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.support_tickets(id) on delete restrict,
  sender_user_id uuid not null references auth.users(id) on delete restrict,
  message text not null check (char_length(btrim(message)) between 1 and 4000),
  created_at timestamptz not null default now()
);

create index support_replies_ticket_created_idx on public.support_replies (ticket_id, created_at);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  notification_type text not null check (notification_type in ('transfer_sent', 'transfer_received', 'support_update', 'security_alert')),
  title text not null check (char_length(title) <= 120),
  body text not null check (char_length(body) <= 500),
  transaction_id uuid references public.transactions(id) on delete restrict,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index notifications_owner_created_idx on public.notifications (owner_user_id, created_at desc);

create table public.kyc_cases (
  id uuid primary key default gen_random_uuid(),
  subject_user_id uuid not null references auth.users(id) on delete restrict,
  status public.kyc_status not null default 'pending',
  provider_name text,
  provider_case_reference text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (subject_user_id)
);

create table public.businesses (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  legal_name text not null check (char_length(btrim(legal_name)) between 2 and 160),
  country_code char(2) not null default 'MZ' check (country_code ~ '^[A-Z]{2}$'),
  status text not null default 'pending_review' check (status in ('pending_review', 'active', 'suspended')),
  created_at timestamptz not null default now()
);

create table public.business_members (
  business_id uuid not null references public.businesses(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('owner', 'admin', 'finance', 'viewer')),
  created_at timestamptz not null default now(),
  primary key (business_id, user_id)
);

create index business_members_user_idx on public.business_members (user_id, business_id);

create table public.integration_services (
  service_key text primary key,
  display_name text not null,
  status text not null default 'pending_activation'
    check (status in ('pending_activation', 'active', 'paused')),
  activation_requirements text[] not null default '{}',
  updated_at timestamptz not null default now()
);

insert into public.integration_services (service_key, display_name, activation_requirements)
values
  ('mpesa_mz', 'M-Pesa Mozambique', array['Commercial agreement', 'Production credentials', 'Reconciliation procedure']),
  ('emola_mz', 'e-Mola', array['Commercial agreement', 'Production credentials', 'Reconciliation procedure']),
  ('movitel', 'Movitel payment services', array['Provider confirmation', 'Production credentials']),
  ('partner_banks', 'Partner bank transfers', array['Bank partnership', 'Settlement and compliance approval']),
  ('international_payouts', 'International payouts', array['Licensed payout partner', 'Regulatory approval', 'Production credentials']),
  ('cards', 'Payment cards', array['Authorized issuer', 'Card program approval', 'Production credentials']),
  ('fx', 'Currency exchange', array['Authorized rate source', 'Conversion partner', 'Compliance review']),
  ('shopping', 'International shopping', array['Merchant agreements', 'Payment provider', 'Refund and dispute process']),
  ('kyc', 'Identity verification', array['Approved KYC provider', 'Data processing agreement', 'Compliance approval']);

create table public.risk_cases (
  id uuid primary key default gen_random_uuid(),
  subject_user_id uuid references auth.users(id) on delete restrict,
  transaction_id uuid references public.transactions(id) on delete restrict,
  category text not null,
  severity text not null check (severity in ('low', 'medium', 'high', 'critical')),
  summary text not null check (char_length(summary) <= 2000),
  status public.risk_case_status not null default 'open',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index risk_cases_queue_idx on public.risk_cases (status, severity, created_at desc);

create function public.is_staff(allowed_roles public.staff_role[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_roles as sr
    where sr.user_id = (select auth.uid())
      and sr.active
      and sr.role = any (allowed_roles)
  );
$$;

create function public.is_business_member(target_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.business_members as bm
    where bm.business_id = target_business_id
      and bm.user_id = (select auth.uid())
  );
$$;

create function public.create_support_ticket(
  p_category text,
  p_subject text,
  p_message text,
  p_transaction_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  ticket_id uuid;
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  if p_category not in ('account', 'transfer', 'security', 'other')
    or p_category is null
    or char_length(btrim(coalesce(p_subject, ''))) not between 4 and 120
    or char_length(btrim(coalesce(p_message, ''))) not between 10 and 4000 then
    raise exception 'Enter a valid support category, subject, and message';
  end if;
  if p_transaction_id is not null and not exists (
    select 1 from public.transactions as t
    where t.id = p_transaction_id
      and (t.initiator_user_id = actor or t.recipient_user_id = actor)
  ) then
    raise exception 'Unable to attach that transaction to this request';
  end if;

  insert into public.support_tickets (owner_user_id, category, subject, message, transaction_id)
  values (actor, p_category, btrim(p_subject), btrim(p_message), p_transaction_id)
  returning id into ticket_id;

  insert into public.audit_events (actor_user_id, subject_user_id, action, entity_type, entity_id)
  values (actor, actor, 'support.ticket.created', 'support_ticket', ticket_id::text);

  return ticket_id;
end;
$$;

create function public.reply_to_support_ticket(p_ticket_id uuid, p_message text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  ticket_owner uuid;
  reply_id uuid;
  staff_reply boolean;
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  if char_length(btrim(coalesce(p_message, ''))) not between 1 and 4000 then
    raise exception 'Enter a message between 1 and 4000 characters';
  end if;

  select st.owner_user_id into ticket_owner
  from public.support_tickets as st
  where st.id = p_ticket_id
  for update;
  if ticket_owner is null then
    raise exception 'Support request not found';
  end if;

  staff_reply := public.is_staff(array['support', 'operations']::public.staff_role[]);
  if actor <> ticket_owner and not staff_reply then
    raise exception 'Not authorized to reply to this support request';
  end if;

  insert into public.support_replies (ticket_id, sender_user_id, message)
  values (p_ticket_id, actor, btrim(p_message))
  returning id into reply_id;

  insert into public.audit_events (
    actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
  ) values (
    actor, ticket_owner, 'support.ticket.reply_added', 'support_ticket', p_ticket_id::text,
    jsonb_build_object('reply_id', reply_id, 'staff_reply', staff_reply)
  );

  if staff_reply then
    insert into public.notifications (owner_user_id, notification_type, title, body)
    values (ticket_owner, 'support_update', 'Support replied',
      'A member of the JFA WALLET support team replied to your request.');
  end if;

  return reply_id;
end;
$$;

create function public.open_business(p_legal_name text, p_country_code text default 'MZ')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  business_id uuid;
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  if char_length(btrim(coalesce(p_legal_name, ''))) not between 2 and 160
    or p_country_code !~ '^[A-Z]{2}$' then
    raise exception 'Enter a valid business name and country code';
  end if;

  insert into public.businesses (owner_user_id, legal_name, country_code)
  values (actor, btrim(p_legal_name), p_country_code)
  returning id into business_id;

  insert into public.business_members (business_id, user_id, role)
  values (business_id, actor, 'owner');

  insert into public.audit_events (actor_user_id, subject_user_id, action, entity_type, entity_id)
  values (actor, actor, 'business.application.created', 'business', business_id::text);

  return business_id;
end;
$$;

create function public.request_kyc_review()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  case_id uuid;
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  insert into public.kyc_cases (subject_user_id, status)
  values (actor, 'pending')
  on conflict (subject_user_id) do update set updated_at = now()
  returning id into case_id;

  insert into public.audit_events (actor_user_id, subject_user_id, action, entity_type, entity_id)
  values (actor, actor, 'kyc.review.requested', 'kyc_case', case_id::text);
  return case_id;
end;
$$;

create function public.mark_notification_read(p_notification_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  update public.notifications
  set read_at = now()
  where id = p_notification_id
    and owner_user_id = (select auth.uid())
    and read_at is null;
end;
$$;

create function public.pause_integration_service(p_service_key text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null
    or not public.is_staff(array['operations']::public.staff_role[]) then
    raise exception 'Not authorized to manage service availability';
  end if;
  update public.integration_services
  set status = 'paused', updated_at = now()
  where service_key = p_service_key and status = 'active';
  if not found then
    raise exception 'Only an active service can be paused';
  end if;
end;
$$;

create function public.audit_service_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    new.updated_at := now();
    insert into public.audit_events (actor_user_id, action, entity_type, entity_id, metadata)
    values (
      auth.uid(), 'service.availability.changed', 'integration_service', new.service_key,
      jsonb_build_object('from', old.status, 'to', new.status)
    );
  end if;
  return new;
end;
$$;

create trigger integration_service_status_audit
before update on public.integration_services
for each row execute function public.audit_service_status_change();

create function public.audit_review_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous_status text;
  next_status text;
begin
  if tg_table_name = 'kyc_cases' then
    previous_status := old.status::text;
    next_status := new.status::text;
    new.updated_at := now();
  elsif tg_table_name = 'risk_cases' then
    previous_status := old.status::text;
    next_status := new.status::text;
    new.updated_at := now();
  else
    previous_status := old.status;
    next_status := new.status;
  end if;

  if next_status is distinct from previous_status then
    insert into public.audit_events (
      actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
    ) values (
      auth.uid(), new.subject_user_id, 'review.status.changed', tg_table_name, new.id::text,
      jsonb_build_object('from', previous_status, 'to', next_status)
    );
  end if;
  return new;
end;
$$;

create trigger kyc_status_audit
before update on public.kyc_cases
for each row execute function public.audit_review_status_change();

create trigger risk_status_audit
before update on public.risk_cases
for each row execute function public.audit_review_status_change();

create function public.audit_risk_case_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.audit_events (
    actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
  ) values (
    auth.uid(), new.subject_user_id, 'risk.case.created', 'risk_case', new.id::text,
    jsonb_build_object('severity', new.severity, 'category', new.category)
  );
  return new;
end;
$$;

create trigger risk_case_created_audit
after insert on public.risk_cases
for each row execute function public.audit_risk_case_created();

create function public.audit_business_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    insert into public.audit_events (
      actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
    ) values (
      auth.uid(), new.owner_user_id, 'business.status.changed', 'business', new.id::text,
      jsonb_build_object('from', old.status, 'to', new.status)
    );
  end if;
  return new;
end;
$$;

create trigger business_status_audit
before update on public.businesses
for each row execute function public.audit_business_status_change();

create function public.audit_support_ticket_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.updated_at := now();
  if new.status is distinct from old.status then
    insert into public.audit_events (
      actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
    ) values (
      auth.uid(), new.owner_user_id, 'support.ticket.status_changed', 'support_ticket', new.id::text,
      jsonb_build_object('from', old.status, 'to', new.status)
    );
    insert into public.notifications (owner_user_id, notification_type, title, body)
    values (new.owner_user_id, 'support_update', 'Support request updated',
      'Your support request status is now ' || replace(new.status::text, '_', ' ') || '.');
  end if;
  return new;
end;
$$;

create trigger support_ticket_status_audit
before update on public.support_tickets
for each row execute function public.audit_support_ticket_change();

create function public.notify_wallet_transfer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'completed' and new.transaction_type = 'internal_transfer' then
    insert into public.notifications (owner_user_id, notification_type, title, body, transaction_id)
    values
      (new.initiator_user_id, 'transfer_sent', 'Transfer sent',
        'Your ' || new.currency || ' transfer was posted. Transaction ID: ' || new.id::text || '.', new.id),
      (new.recipient_user_id, 'transfer_received', 'Transfer received',
        'You received ' || new.currency || ' in your JFA WALLET.', new.id);
  end if;
  return new;
end;
$$;

create trigger wallet_transfer_notifications
after insert on public.transactions
for each row execute function public.notify_wallet_transfer();

alter table public.staff_roles enable row level security;
alter table public.support_tickets enable row level security;
alter table public.support_replies enable row level security;
alter table public.notifications enable row level security;
alter table public.kyc_cases enable row level security;
alter table public.businesses enable row level security;
alter table public.business_members enable row level security;
alter table public.integration_services enable row level security;
alter table public.risk_cases enable row level security;

create policy staff_roles_read_self on public.staff_roles
for select to authenticated using (user_id = (select auth.uid()));

create policy support_tickets_read_owner_or_staff on public.support_tickets
for select to authenticated using (
  owner_user_id = (select auth.uid())
  or public.is_staff(array['support', 'compliance', 'risk', 'operations']::public.staff_role[])
);

create policy support_tickets_update_staff on public.support_tickets
for update to authenticated
using (public.is_staff(array['support', 'operations']::public.staff_role[]))
with check (public.is_staff(array['support', 'operations']::public.staff_role[]));

create policy support_replies_read_ticket_owner_or_staff on public.support_replies
for select to authenticated using (
  exists (
    select 1 from public.support_tickets as st
    where st.id = support_replies.ticket_id
      and (
        st.owner_user_id = (select auth.uid())
        or public.is_staff(array['support', 'compliance', 'risk', 'operations']::public.staff_role[])
      )
  )
);

create policy notifications_read_owner on public.notifications
for select to authenticated using (owner_user_id = (select auth.uid()));

create policy notifications_update_owner on public.notifications
for update to authenticated
using (owner_user_id = (select auth.uid()))
with check (owner_user_id = (select auth.uid()));

create policy kyc_read_subject_or_compliance on public.kyc_cases
for select to authenticated using (
  subject_user_id = (select auth.uid())
  or public.is_staff(array['compliance']::public.staff_role[])
);

create policy businesses_read_member on public.businesses
for select to authenticated using (
  public.is_business_member(id)
  or public.is_staff(array['operations', 'compliance']::public.staff_role[])
);

create policy business_members_read_member on public.business_members
for select to authenticated using (public.is_business_member(business_id));

create policy integration_services_read_authenticated on public.integration_services
for select to authenticated using (true);

create policy risk_cases_read_risk_staff on public.risk_cases
for select to authenticated using (
  public.is_staff(array['risk', 'compliance']::public.staff_role[])
);

create policy risk_cases_update_risk_staff on public.risk_cases
for update to authenticated
using (public.is_staff(array['risk', 'compliance']::public.staff_role[]))
with check (public.is_staff(array['risk', 'compliance']::public.staff_role[]));

create policy audit_events_read_compliance on public.audit_events
for select to authenticated using (
  public.is_staff(array['compliance', 'risk']::public.staff_role[])
);

create policy profiles_read_staff on public.profiles
for select to authenticated using (
  public.is_staff(array['operations', 'compliance', 'risk']::public.staff_role[])
);

create policy transactions_read_staff on public.transactions
for select to authenticated using (
  public.is_staff(array['operations', 'compliance', 'risk']::public.staff_role[])
);

create policy kyc_update_compliance on public.kyc_cases
for update to authenticated
using (public.is_staff(array['compliance']::public.staff_role[]))
with check (public.is_staff(array['compliance']::public.staff_role[]));

create policy business_update_operations on public.businesses
for update to authenticated
using (public.is_staff(array['operations', 'compliance']::public.staff_role[]))
with check (public.is_staff(array['operations', 'compliance']::public.staff_role[]));

revoke all on public.staff_roles, public.support_tickets, public.support_replies, public.notifications,
  public.kyc_cases, public.businesses, public.business_members,
  public.integration_services, public.risk_cases from anon, authenticated, service_role;
grant select on public.staff_roles, public.support_tickets, public.support_replies, public.notifications,
  public.kyc_cases, public.businesses, public.business_members,
  public.integration_services, public.risk_cases to authenticated;
grant update (status) on public.support_tickets to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant update (status) on public.kyc_cases to authenticated;
grant update (status) on public.businesses to authenticated;
grant update (status) on public.risk_cases to authenticated;
grant update (status) on public.integration_services to service_role;
grant insert on public.risk_cases to service_role;
grant select on public.audit_events to authenticated;

grant execute on function public.create_support_ticket(text, text, text, uuid) to authenticated;
grant execute on function public.reply_to_support_ticket(uuid, text) to authenticated;
grant execute on function public.open_business(text, text) to authenticated;
grant execute on function public.request_kyc_review() to authenticated;
grant execute on function public.mark_notification_read(uuid) to authenticated;
grant execute on function public.is_staff(public.staff_role[]) to authenticated;
grant execute on function public.is_business_member(uuid) to authenticated;
grant execute on function public.pause_integration_service(text) to authenticated;
revoke all on function public.is_staff(public.staff_role[]) from public, anon;
revoke all on function public.is_business_member(uuid) from public, anon;
revoke all on function public.create_support_ticket(text, text, text, uuid) from public, anon;
revoke all on function public.reply_to_support_ticket(uuid, text) from public, anon;
revoke all on function public.open_business(text, text) from public, anon;
revoke all on function public.request_kyc_review() from public, anon;
revoke all on function public.mark_notification_read(uuid) from public, anon;
revoke all on function public.pause_integration_service(text) from public, anon;
revoke all on function public.audit_support_ticket_change() from public, anon, authenticated;
revoke all on function public.notify_wallet_transfer() from public, anon, authenticated;
revoke all on function public.audit_service_status_change() from public, anon, authenticated;
revoke all on function public.audit_review_status_change() from public, anon, authenticated;
revoke all on function public.audit_risk_case_created() from public, anon, authenticated;
revoke all on function public.audit_business_status_change() from public, anon, authenticated;

commit;
