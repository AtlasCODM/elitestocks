#!/usr/bin/env python3
"""Local cluster only: concurrent psql sessions, no external DB connections."""
import concurrent.futures
import json
import os
import subprocess

if not os.environ.get("PGHOST", "").startswith("/tmp/elitestocks-engine-test."):
    raise SystemExit("Refusing database tests outside the isolated local test cluster")

WORKSPACE = "00000000-0000-0000-0000-000000000001"
USER = "00000000-0000-0000-0000-000000000004"
ADMIN = "00000000-0000-0000-0000-000000000001"


def sql(query, check=True):
    result = subprocess.run(
        ["psql", "-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", query],
        capture_output=True,
        text=True,
    )
    if check and result.returncode:
        raise AssertionError(result.stderr)
    return result


def value(query):
    return sql(query).stdout.strip()


def actor_query(actor, statement):
    return f"BEGIN; SET LOCAL request.jwt.claim.sub='{actor}'; {statement}; COMMIT;"


def parallel(query, count=8):
    with concurrent.futures.ThreadPoolExecutor(max_workers=count) as executor:
        return list(executor.map(lambda _: sql(query, check=False), range(count)))


def passed(message):
    print("PASS:", message, flush=True)


sql(
    f"INSERT INTO auth.users(id,email) VALUES ('{USER}','concurrent@test.invalid'); "
    f"UPDATE public.wallets SET balance=1000 WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND asset='USDT';"
)
create = actor_query(
    USER,
    f"SELECT public.workspace_engine_create_investment('{WORKSPACE}','Starter 3D',250)",
)
results = parallel(create)
successes = [json.loads(result.stdout) for result in results if result.returncode == 0]
assert len(successes) == 4, f"Expected 4 successful debits, got {len(successes)}"
assert value(
    f"SELECT balance FROM public.wallets WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND asset='USDT'"
) == "0.0000000000"
assert value(
    f"SELECT count(*) FROM public.transactions WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND type='investment'"
) == "4"
passed("concurrent creation cannot overspend or lose principal ledger entries")

position = successes[0]["id"]
cancel = actor_query(
    USER,
    f"SELECT public.workspace_engine_cancel_position('{WORKSPACE}','{position}','investment')",
)
parallel(cancel)
assert value(
    f"SELECT balance FROM public.wallets WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND asset='USDT'"
) == "250.0000000000"
assert value(
    f"SELECT count(*) FROM public.transactions WHERE workspace_id='{WORKSPACE}' "
    f"AND reference_id='{position}' AND type='return'"
) == "1"
passed("concurrent cancellation credits principal once")

profit_position = successes[1]["id"]
verify = actor_query(
    ADMIN,
    f"SELECT public.workspace_engine_record_performance('{WORKSPACE}','investment',"
    f"'{profit_position}',25,'evidence:concurrent-trades','contract:concurrent-terms')",
)
verification = parallel(verify)
assert sum(result.returncode == 0 for result in verification) == 1
passed("concurrent duplicate performance verification is rejected")
sql(
    f"UPDATE public.investments SET created_at=clock_timestamp()-interval '2 days', "
    f"matures_at=clock_timestamp()-interval '1 second' WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND status='active'"
)
results = parallel("SELECT public.engine_process_jobs()")
assert all(result.returncode == 0 for result in results), [result.stderr for result in results]
assert value(
    f"SELECT balance FROM public.wallets WHERE workspace_id='{WORKSPACE}' "
    f"AND user_id='{USER}' AND asset='USDT'"
) == "1025.0000000000"
passed("concurrent maturity processors release principals and verified profit exactly once")

config = json.loads(
    value(
        f"SELECT config FROM public.workspace_investment_engine_config "
        f"WHERE workspace_id='{WORKSPACE}'"
    )
)
version = config["version"]
config["minDeposit"] = 10
payload = json.dumps(config).replace("'", "''")
update = actor_query(
    ADMIN,
    f"SELECT public.update_workspace_financial_configuration('{WORKSPACE}',{version},'{payload}'::jsonb)",
)
results = parallel(update)
assert sum(result.returncode == 0 for result in results) == 1
assert int(
    value(
        f"SELECT version FROM public.workspace_investment_engine_config "
        f"WHERE workspace_id='{WORKSPACE}'"
    )
) == version + 1
passed("concurrent administrator saves prevent lost updates using expected version")

# The old settings screen and engine screen must update the same workspace record.
for _ in range(5):
    config = json.loads(
        value(
            f"SELECT config FROM public.workspace_investment_engine_config "
            f"WHERE workspace_id='{WORKSPACE}'"
        )
    )
    version = config["version"]
    config["minWithdrawal"] = 30
    config["maxWithdrawal"] = 700
    payload = json.dumps(config).replace("'", "''")
    queries = [
        actor_query(
            ADMIN,
            f"SELECT public.update_workspace_financial_configuration('{WORKSPACE}',"
            f"{version},'{payload}'::jsonb)",
        ),
        actor_query(
            ADMIN,
            f"SELECT public.update_workspace_financial_settings('{WORKSPACE}',"
            "'test-btc-address','test-eth-address','test-sol-address',"
            "'test-usdt-address',31,701)",
        ),
    ]
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
        results = list(executor.map(lambda query: sql(query, check=False), queries))
    assert not any("deadlock" in result.stderr.lower() for result in results), [
        result.stderr for result in results
    ]
    assert value(
        f"SELECT (c.config->>'minWithdrawal')::numeric=s.min_withdrawal "
        f"AND (c.config->>'maxWithdrawal')::numeric=s.max_withdrawal "
        f"FROM public.workspace_investment_engine_config c "
        f"JOIN public.workspace_platform_settings s USING(workspace_id) "
        f"WHERE c.workspace_id='{WORKSPACE}'"
    ) == "t"
passed("workspace settings and investment config writes stay synchronized without deadlock")
