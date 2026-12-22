\set ON_ERROR_STOP on

begin;

insert into auth.users (id, email, raw_user_meta_data)
values
  ('10000000-0000-4000-8000-000000000001', 'sender@example.test', '{"display_name":"Sender"}'),
  ('10000000-0000-4000-8000-000000000002', 'recipient@example.test', '{"display_name":"Recipient"}'),
  ('10000000-0000-4000-8000-000000000003', 'staff@example.test', '{"display_name":"Staff"}'),
  ('10000000-0000-4000-8000-000000000004', 'treasury@example.test', '{"display_name":"Test funding fixture"}'),
  ('10000000-0000-4000-8000-000000000005', 'recipient-two@example.test', '{"display_name":"Second recipient"}');

insert into public.transactions (
  id, initiator_user_id, recipient_user_id, transaction_type, amount, currency, status, description
) values (
  '20000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000004',
  'deposit', 100, 'MZN', 'completed', 'Local test fixture only'
);

insert into public.ledger_entries (transaction_id, wallet_id, currency, amount)
select
  '20000000-0000-4000-8000-000000000001',
  wa.id,
  'MZN',
  case wa.owner_user_id
    when '10000000-0000-4000-8000-000000000001' then 100
    else -100
  end
from public.wallet_accounts as wa
where wa.owner_user_id in (
  '10000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000004'
) and wa.currency = 'MZN';

insert into public.staff_roles (user_id, role)
values ('10000000-0000-4000-8000-000000000003', 'support');

commit;

set role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000001', false);

do $$
declare
  visible_wallets integer;
  visible_foreign_wallets integer;
  available numeric;
  prior_count integer;
  transfer_id uuid;
  replayed_id uuid;
  ticket_id uuid;
  rejected boolean := false;
  mismatch_rejected boolean := false;
begin
  select count(*) into visible_wallets
  from public.wallet_accounts
  where owner_user_id = auth.uid();
  if visible_wallets <> 1 then
    raise exception 'Expected one own wallet, found %', visible_wallets;
  end if;

  select count(*) into visible_foreign_wallets
  from public.wallet_accounts
  where owner_user_id = '10000000-0000-4000-8000-000000000002';
  if visible_foreign_wallets <> 0 then
    raise exception 'RLS exposed another user wallet';
  end if;

  begin
    insert into public.ledger_entries (transaction_id, wallet_id, currency, amount)
    values (gen_random_uuid(), gen_random_uuid(), 'MZN', 100);
    raise exception 'Authenticated user unexpectedly inserted a ledger entry';
  exception when insufficient_privilege then
    null;
  end;

  begin
    insert into public.transactions (initiator_user_id, transaction_type, amount, currency)
    values (auth.uid(), 'deposit', 100, 'MZN');
    raise exception 'Authenticated user unexpectedly inserted a transaction';
  exception when insufficient_privilege then
    null;
  end;

  begin
    update public.wallet_accounts set status = 'frozen' where owner_user_id = auth.uid();
    raise exception 'Authenticated user unexpectedly modified a wallet';
  exception when insufficient_privilege then
    null;
  end;

  begin
    update public.transactions set status = 'reversed' where initiator_user_id = auth.uid();
    raise exception 'Authenticated user unexpectedly changed transaction status';
  exception when insufficient_privilege then
    null;
  end;

  begin
    perform public.transfer_wallet(
      'recipient@example.test', 101, 'MZN',
      '30000000-0000-4000-8000-000000000001'
    );
  exception when raise_exception then
    rejected := true;
  end;
  if not rejected then
    raise exception 'Transfer spent funds that did not exist';
  end if;

  select count(*) into prior_count
  from public.transactions
  where initiator_user_id = auth.uid() and transaction_type = 'internal_transfer';
  if prior_count <> 0 then
    raise exception 'Failed transfer left a transaction record';
  end if;

  transfer_id := public.transfer_wallet(
    'recipient@example.test', 30, 'MZN',
    '30000000-0000-4000-8000-000000000002'
  );
  replayed_id := public.transfer_wallet(
    'recipient@example.test', 30, 'MZN',
    '30000000-0000-4000-8000-000000000002'
  );
  if transfer_id <> replayed_id then
    raise exception 'Idempotent retry created a different transaction';
  end if;
  begin
    perform public.transfer_wallet(
      'recipient@example.test', 31, 'MZN',
      '30000000-0000-4000-8000-000000000002'
    );
  exception when raise_exception then
    mismatch_rejected := true;
  end;
  if not mismatch_rejected then
    raise exception 'Idempotency key reuse with changed parameters was allowed';
  end if;

  select available_balance into available
  from public.wallet_balances
  where owner_user_id = auth.uid() and currency = 'MZN';
  if available <> 70 then
    raise exception 'Expected sender balance 70, found %', available;
  end if;

  ticket_id := public.create_support_ticket(
    'transfer', 'Transfer test', 'Support request for the test transfer.', transfer_id
  );
  if (select count(*) from public.support_tickets where owner_user_id = auth.uid() and id = ticket_id) <> 1 then
    raise exception 'Support request was not visible to its owner';
  end if;

  perform public.open_business('JFA Test Trading', 'MZ');
  if (select count(*) from public.businesses) <> 1 then
    raise exception 'Business application was not visible to its owner';
  end if;

  perform public.request_kyc_review();
  if (select count(*) from public.kyc_cases where subject_user_id = auth.uid()) <> 1 then
    raise exception 'KYC request was not visible to its owner';
  end if;

  if (select count(*) from public.notifications where owner_user_id = auth.uid() and notification_type = 'transfer_sent') <> 1 then
    raise exception 'Sender transfer notification was not created';
  end if;
end
$$;

reset role;

set role service_role;
do $$
begin
  begin
    update public.wallet_accounts set status = 'frozen';
    raise exception 'Service role unexpectedly modified a wallet table';
  exception when insufficient_privilege then
    null;
  end;
  begin
    insert into public.ledger_entries (transaction_id, wallet_id, currency, amount)
    values (gen_random_uuid(), gen_random_uuid(), 'MZN', 1);
    raise exception 'Service role unexpectedly inserted a ledger entry';
  exception when insufficient_privilege then
    null;
  end;
end
$$;
reset role;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000003', false);
set role authenticated;

do $$
declare
  v_ticket_id uuid;
begin
  if (select count(*) from public.support_tickets) <> 1 then
    raise exception 'Support staff could not review the ticket queue';
  end if;
  if (select count(*) from public.transactions) <> 0 then
    raise exception 'Support-only staff were granted transaction oversight';
  end if;
  if (select count(*) from public.profiles where user_id <> auth.uid()) <> 0 then
    raise exception 'Support-only staff were granted profile oversight';
  end if;
  select id into v_ticket_id from public.support_tickets limit 1;
  perform public.reply_to_support_ticket(v_ticket_id, 'Your support team replied.');
  if (select count(*) from public.support_replies as sr where sr.ticket_id = v_ticket_id) <> 1 then
    raise exception 'Support staff reply could not be read';
  end if;
end
$$;

reset role;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000002', false);
set role authenticated;

do $$
declare
  recipient_balance numeric;
begin
  if (select count(*) from public.wallet_balances) <> 1 then
    raise exception 'Recipient cannot see their own wallet balance';
  end if;
  select available_balance into recipient_balance
  from public.wallet_balances
  where owner_user_id = auth.uid();
  if recipient_balance <> 30 then
    raise exception 'Recipient did not receive the double-entry transfer; balance is %', recipient_balance;
  end if;
  if (select count(*) from public.notifications where notification_type = 'transfer_received') <> 1 then
    raise exception 'Recipient transfer notification was not created';
  end if;
  if (select count(*) from public.support_tickets) <> 0 then
    raise exception 'Recipient can read another user support request';
  end if;
  if (select count(*) from public.support_replies) <> 0 then
    raise exception 'Recipient can read another user support reply';
  end if;
  if (select count(*) from public.transactions where transaction_type = 'internal_transfer') <> 1 then
    raise exception 'Recipient cannot see their own transaction';
  end if;
end
$$;

reset role;
