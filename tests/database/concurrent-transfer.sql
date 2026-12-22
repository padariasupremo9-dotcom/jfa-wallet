\set ON_ERROR_STOP on

set role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000001', false);

do $$
begin
  perform pg_sleep(0.4);
  perform public.transfer_wallet(
    current_setting('jfa.test.recipient'),
    50,
    'MZN',
    current_setting('jfa.test.idempotency')::uuid
  );
  raise notice 'TRANSFER_RESULT=success';
exception when raise_exception then
  if sqlerrm not like 'Unable to complete transfer.%' then
    raise;
  end if;
  raise notice 'TRANSFER_RESULT=rejected';
end
$$;

reset role;
