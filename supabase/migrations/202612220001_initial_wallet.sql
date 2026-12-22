begin;

create extension if not exists pgcrypto;

create type public.account_type as enum ('personal', 'business');
create type public.transaction_status as enum (
  'pending', 'processing', 'completed', 'failed', 'reversed', 'refunded', 'cancelled'
);

create table public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '' check (char_length(display_name) <= 120),
  account_type public.account_type not null default 'personal',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.wallet_accounts (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  currency text not null check (currency in ('MZN', 'USD', 'EUR', 'GBP', 'ZAR', 'CNY')),
  status text not null default 'active' check (status in ('active', 'frozen', 'closed')),
  created_at timestamptz not null default now(),
  unique (owner_user_id, currency),
  unique (id, currency)
);

create table public.transactions (
  id uuid primary key default gen_random_uuid(),
  initiator_user_id uuid not null references auth.users(id) on delete restrict,
  recipient_user_id uuid references auth.users(id) on delete restrict,
  transaction_type text not null check (
    transaction_type in ('internal_transfer', 'deposit', 'withdrawal', 'payment', 'refund', 'card', 'adjustment')
  ),
  amount numeric(20, 2) not null check (amount > 0),
  fee_amount numeric(20, 2) not null default 0 check (fee_amount >= 0),
  currency text not null check (currency in ('MZN', 'USD', 'EUR', 'GBP', 'ZAR', 'CNY')),
  status public.transaction_status not null default 'pending',
  provider_reference text,
  description text not null default '',
  idempotency_key uuid,
  created_at timestamptz not null default now(),
  unique (id, currency),
  unique (initiator_user_id, idempotency_key)
);

create index transactions_initiator_created_idx on public.transactions (initiator_user_id, created_at desc);
create index transactions_recipient_created_idx on public.transactions (recipient_user_id, created_at desc);

create table public.ledger_entries (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null,
  wallet_id uuid not null,
  currency text not null,
  amount numeric(20, 2) not null check (amount <> 0),
  created_at timestamptz not null default now(),
  foreign key (transaction_id, currency) references public.transactions(id, currency) on delete restrict,
  foreign key (wallet_id, currency) references public.wallet_accounts(id, currency) on delete restrict
);

create index ledger_entries_wallet_created_idx on public.ledger_entries (wallet_id, created_at desc);
create index ledger_entries_transaction_idx on public.ledger_entries (transaction_id);

create table public.idempotency_records (
  user_id uuid not null references auth.users(id) on delete restrict,
  idempotency_key uuid not null,
  request_fingerprint text not null,
  transaction_id uuid references public.transactions(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (user_id, idempotency_key)
);

create table public.audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  subject_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index audit_events_subject_created_idx on public.audit_events (subject_user_id, created_at desc);

create function public.create_user_wallet()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (user_id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''));
  insert into public.wallet_accounts (owner_user_id, currency)
  values (new.id, 'MZN');
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.create_user_wallet();

create function public.reject_ledger_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Ledger entries are immutable';
end;
$$;

create trigger ledger_entries_immutable
before update or delete on public.ledger_entries
for each row execute function public.reject_ledger_mutation();

create function public.reject_audit_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Audit events are immutable';
end;
$$;

create trigger audit_events_immutable
before update or delete on public.audit_events
for each row execute function public.reject_audit_mutation();

create function public.ensure_transaction_balanced()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  checked_transaction_id uuid := coalesce(new.transaction_id, old.transaction_id);
  transaction_status public.transaction_status;
  entry_count bigint;
  net_amount numeric(20, 2);
begin
  select t.status into transaction_status
  from public.transactions as t
  where t.id = checked_transaction_id;

  if transaction_status = 'completed' then
    select count(*), coalesce(sum(le.amount), 0)
    into entry_count, net_amount
    from public.ledger_entries as le
    where le.transaction_id = checked_transaction_id;

    if entry_count < 2 or net_amount <> 0 then
      raise exception 'Completed transaction % must have balanced ledger entries', checked_transaction_id;
    end if;
  end if;
  return null;
end;
$$;

create constraint trigger ledger_transaction_balanced
after insert or update or delete on public.ledger_entries
deferrable initially deferred
for each row execute function public.ensure_transaction_balanced();

create function public.ensure_completed_transaction_balanced()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  transaction_type text;
  sender_user_id uuid;
  recipient_user_id uuid;
  entry_count bigint;
  net_amount numeric(20, 2);
  incoming_amount numeric(20, 2);
  outgoing_amount numeric(20, 2);
  valid_sender_entries bigint;
  valid_recipient_entries bigint;
begin
  if new.status = 'completed' then
    select t.transaction_type, t.initiator_user_id, t.recipient_user_id
    into transaction_type, sender_user_id, recipient_user_id
    from public.transactions as t
    where t.id = new.id;

    select
      count(le.id),
      coalesce(sum(le.amount), 0),
      coalesce(sum(le.amount) filter (where le.amount > 0), 0),
      coalesce(sum(le.amount) filter (where le.amount < 0), 0),
      count(*) filter (where le.amount < 0 and wa.owner_user_id = sender_user_id),
      count(*) filter (where le.amount > 0 and wa.owner_user_id = recipient_user_id)
    into entry_count, net_amount, incoming_amount, outgoing_amount, valid_sender_entries, valid_recipient_entries
    from public.ledger_entries as le
    join public.wallet_accounts as wa on wa.id = le.wallet_id
    where le.transaction_id = new.id;

    if entry_count < 2 or net_amount <> 0 then
      raise exception 'Completed transaction % must have balanced ledger entries', new.id;
    end if;
    if transaction_type = 'internal_transfer'
      and (entry_count <> 2
        or incoming_amount <> new.amount
        or outgoing_amount <> -new.amount
        or valid_sender_entries <> 1
        or valid_recipient_entries <> 1) then
      raise exception 'Internal transfer % has invalid ledger postings', new.id;
    end if;
  end if;
  return null;
end;
$$;

create constraint trigger completed_transaction_balanced
after insert or update on public.transactions
deferrable initially deferred
for each row execute function public.ensure_completed_transaction_balanced();

create view public.wallet_balances
with (security_invoker = true)
as
select
  wa.id as wallet_id,
  wa.owner_user_id,
  wa.currency,
  wa.status,
  coalesce(sum(le.amount), 0)::numeric(20, 2) as available_balance,
  0::numeric(20, 2) as pending_balance
from public.wallet_accounts as wa
left join public.ledger_entries as le on le.wallet_id = wa.id
group by wa.id, wa.owner_user_id, wa.currency, wa.status;

create view public.wallet_transactions
with (security_invoker = true)
as
select
  t.id,
  t.initiator_user_id,
  t.recipient_user_id,
  t.transaction_type,
  t.amount,
  t.fee_amount,
  t.currency,
  t.status,
  t.provider_reference,
  t.description,
  t.created_at
from public.transactions as t;

create function public.open_wallet(p_currency text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_wallet_id uuid;
  actor uuid := auth.uid();
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  if p_currency is null or p_currency not in ('MZN', 'USD', 'EUR', 'GBP', 'ZAR', 'CNY') then
    raise exception 'Unsupported currency';
  end if;

  insert into public.wallet_accounts (owner_user_id, currency)
  values (actor, p_currency)
  on conflict (owner_user_id, currency) do update set currency = excluded.currency
  returning id into new_wallet_id;

  return new_wallet_id;
end;
$$;

create function public.transfer_wallet(
  p_recipient_contact text,
  p_amount numeric,
  p_currency text,
  p_idempotency_key uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  recipient uuid;
  source_wallet uuid;
  target_wallet uuid;
  transfer_id uuid;
  previous_transaction uuid;
  existing_fingerprint text;
  request_fingerprint text;
  normalized_contact text := lower(btrim(p_recipient_contact));
  amount_value numeric(20, 2) := p_amount;
  locked_wallet uuid;
  available numeric(20, 2);
begin
  if actor is null then
    raise exception 'Authentication required';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required';
  end if;
  if amount_value is null or amount_value <= 0 or p_amount <> amount_value then
    raise exception 'Amount must be positive and have at most two decimal places';
  end if;
  if p_currency is null or p_currency not in ('MZN', 'USD', 'EUR', 'GBP', 'ZAR', 'CNY') then
    raise exception 'Unsupported currency';
  end if;
  if normalized_contact is null or normalized_contact = '' then
    raise exception 'Recipient is required';
  end if;

  request_fingerprint := normalized_contact || ':' || amount_value::text || ':' || p_currency;
  insert into public.idempotency_records (user_id, idempotency_key, request_fingerprint)
  values (actor, p_idempotency_key, request_fingerprint)
  on conflict (user_id, idempotency_key) do nothing;

  select ir.request_fingerprint, ir.transaction_id
  into existing_fingerprint, previous_transaction
  from public.idempotency_records as ir
  where ir.user_id = actor and ir.idempotency_key = p_idempotency_key
  for update;

  if existing_fingerprint <> request_fingerprint then
    raise exception 'Idempotency key was already used for another request';
  end if;
  if previous_transaction is not null then
    return previous_transaction;
  end if;

  select u.id into recipient
  from auth.users as u
  where (lower(u.email) = normalized_contact or u.phone = btrim(p_recipient_contact))
    and u.id <> actor
    and u.deleted_at is null
  limit 1;
  if recipient is null then
    raise exception 'Unable to complete transfer. Check recipient, currency, and available funds.';
  end if;

  select wa.id into source_wallet
  from public.wallet_accounts as wa
  where wa.owner_user_id = actor and wa.currency = p_currency and wa.status = 'active';
  select wa.id into target_wallet
  from public.wallet_accounts as wa
  where wa.owner_user_id = recipient and wa.currency = p_currency and wa.status = 'active';
  if source_wallet is null or target_wallet is null then
    raise exception 'Unable to complete transfer. Check recipient, currency, and available funds.';
  end if;

  for locked_wallet in
    select wa.id from public.wallet_accounts as wa
    where wa.id in (source_wallet, target_wallet)
    order by wa.id
    for update
  loop
    null;
  end loop;

  if not exists (
    select 1 from public.wallet_accounts as wa
    where wa.id = source_wallet and wa.status = 'active'
  ) or not exists (
    select 1 from public.wallet_accounts as wa
    where wa.id = target_wallet and wa.status = 'active'
  ) then
    raise exception 'Unable to complete transfer. Check recipient, currency, and available funds.';
  end if;

  select coalesce(sum(le.amount), 0)::numeric(20, 2) into available
  from public.ledger_entries as le
  where le.wallet_id = source_wallet;
  if available < amount_value then
    raise exception 'Unable to complete transfer. Check recipient, currency, and available funds.';
  end if;

  insert into public.transactions (
    initiator_user_id, recipient_user_id, transaction_type, amount, fee_amount,
    currency, status, description, idempotency_key
  ) values (
    actor, recipient, 'internal_transfer', amount_value, 0,
    p_currency, 'completed', 'JFA WALLET transfer', p_idempotency_key
  ) returning id into transfer_id;

  insert into public.ledger_entries (transaction_id, wallet_id, currency, amount)
  values
    (transfer_id, source_wallet, p_currency, -amount_value),
    (transfer_id, target_wallet, p_currency, amount_value);

  update public.idempotency_records
  set transaction_id = transfer_id
  where user_id = actor and idempotency_key = p_idempotency_key;

  insert into public.audit_events (
    actor_user_id, subject_user_id, action, entity_type, entity_id, metadata
  ) values (
    actor, actor, 'wallet.internal_transfer.posted', 'transaction', transfer_id::text,
    jsonb_build_object('currency', p_currency, 'amount', amount_value, 'recipient_user_id', recipient)
  );

  return transfer_id;
end;
$$;

alter table public.profiles enable row level security;
alter table public.wallet_accounts enable row level security;
alter table public.transactions enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.idempotency_records enable row level security;
alter table public.audit_events enable row level security;

create policy profiles_select_own on public.profiles for select to authenticated using (user_id = (select auth.uid()));
create policy profiles_update_own on public.profiles for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy wallet_accounts_select_own on public.wallet_accounts for select to authenticated using (owner_user_id = (select auth.uid()));
create policy transactions_select_participant on public.transactions for select to authenticated
  using (initiator_user_id = (select auth.uid()) or recipient_user_id = (select auth.uid()));
create policy ledger_entries_select_wallet_owner on public.ledger_entries for select to authenticated
  using (exists (
    select 1 from public.wallet_accounts as wa
    where wa.id = ledger_entries.wallet_id and wa.owner_user_id = (select auth.uid())
  ));
create policy audit_events_select_subject on public.audit_events for select to authenticated
  using (subject_user_id = (select auth.uid()));

revoke all on public.profiles, public.wallet_accounts, public.transactions, public.ledger_entries,
  public.idempotency_records, public.audit_events from anon, authenticated, service_role;
grant select on public.profiles, public.wallet_accounts, public.wallet_balances,
  public.transactions, public.wallet_transactions to authenticated;
grant update (display_name) on public.profiles to authenticated;
grant select on public.ledger_entries, public.audit_events to authenticated;
grant execute on function public.open_wallet(text) to authenticated;
grant execute on function public.transfer_wallet(text, numeric, text, uuid) to authenticated;
revoke all on function public.open_wallet(text) from public, anon;
revoke all on function public.transfer_wallet(text, numeric, text, uuid) from public, anon;
revoke all on function public.create_user_wallet() from public, anon, authenticated;
revoke all on function public.reject_ledger_mutation() from public, anon, authenticated;
revoke all on function public.reject_audit_mutation() from public, anon, authenticated;
revoke all on function public.ensure_transaction_balanced() from public, anon, authenticated;
revoke all on function public.ensure_completed_transaction_balanced() from public, anon, authenticated;

commit;
