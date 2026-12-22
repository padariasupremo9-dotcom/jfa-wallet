#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
CONTAINER="jfa-wallet-db-test-$$"

cleanup() {
  docker stop "$CONTAINER" >/dev/null 2>&1 || true
}
trap cleanup EXIT HUP INT TERM

docker run --detach --rm --name "$CONTAINER" \
  -e POSTGRES_PASSWORD=local-test-only \
  postgres:17-alpine >/dev/null

ready=0
for _ in $(seq 1 40); do
  if docker exec "$CONTAINER" pg_isready -U postgres >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [ "$ready" -ne 1 ]; then
  echo "Local PostgreSQL did not become ready." >&2
  exit 1
fi

docker cp "$ROOT/tests/database/bootstrap.sql" "$CONTAINER:/tmp/bootstrap.sql"
docker cp "$ROOT/supabase/migrations/202612220001_initial_wallet.sql" "$CONTAINER:/tmp/001_initial.sql"
docker cp "$ROOT/supabase/migrations/202612220002_support_business_admin.sql" "$CONTAINER:/tmp/002_support.sql"
docker cp "$ROOT/tests/database/security.sql" "$CONTAINER:/tmp/security.sql"
docker cp "$ROOT/tests/database/concurrent-transfer.sql" "$CONTAINER:/tmp/concurrent-transfer.sql"
docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -f /tmp/bootstrap.sql
docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -f /tmp/001_initial.sql
docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -f /tmp/002_support.sql
docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -f /tmp/security.sql

docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres \
  -c "set jfa.test.recipient='recipient@example.test'; set jfa.test.idempotency='30000000-0000-4000-8000-000000000003';" \
  -f /tmp/concurrent-transfer.sql >/tmp/jfa-transfer-one.log 2>&1 &
first_pid=$!
docker exec "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres \
  -c "set jfa.test.recipient='recipient-two@example.test'; set jfa.test.idempotency='30000000-0000-4000-8000-000000000004';" \
  -f /tmp/concurrent-transfer.sql >/tmp/jfa-transfer-two.log 2>&1 &
second_pid=$!
wait "$first_pid"
wait "$second_pid"

results=$(grep -h -o 'TRANSFER_RESULT=[a-z]*' /tmp/jfa-transfer-one.log /tmp/jfa-transfer-two.log | sort | tr '\n' ' ')
if [ "$results" != "TRANSFER_RESULT=rejected TRANSFER_RESULT=success " ]; then
  cat /tmp/jfa-transfer-one.log /tmp/jfa-transfer-two.log >&2
  echo "Concurrent transfer test expected one success and one rejected transfer; got: $results" >&2
  exit 1
fi
final_balance=$(docker exec "$CONTAINER" psql -At -U postgres -d postgres -c \
  "select available_balance from public.wallet_balances where owner_user_id='10000000-0000-4000-8000-000000000001' and currency='MZN'")
if [ "$final_balance" != "20.00" ]; then
  echo "Concurrent transfers produced an unexpected sender balance: $final_balance" >&2
  exit 1
fi

echo "Database migrations, ledger/RLS, idempotency, and concurrent transfer tests passed."
