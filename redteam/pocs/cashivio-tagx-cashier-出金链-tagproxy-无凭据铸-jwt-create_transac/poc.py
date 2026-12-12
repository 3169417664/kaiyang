Observed contract (oreonbet brand_id=2, casino_id=1):
- TAGProxy.aspx needs only RTG_PID; HashedPassword can be wrong/absent; JWT identity = {event_id, brand_id, website_id, customer_account_id, user_id, currency, amount:null, exp}.
- update_session accessToken is 479 chars, exp 10 min, identity same.
- withdraw form: methodId=16 (ECurrency), optionId=31 (E-Currency), formAssignmentId=2, formId=12, formTypeId=3, modalTypeId=2; amount min 20 / max 2000 USD; feeTotal 0 for LTC.
- create_transaction sync errors: amount<20 -> code101 "below the minimum allowed of 20.00 USD".
- create_transaction accepts amount=20/2000 on a zero-balance account -> code100 + transactionId, then manualStatus=Rejected within seconds; isPending stays 0.
- limiter: "HTTP 429 {\"error\":\"Rate limit exceeded: 1 per 1 second\"}"; 5 distinct TAGProxy sessions for the same account fired simultaneously -> only 1 HTTP 200, so the limiter is account-keyed (not session/token); IP dimension not separately validated.
- cancel: PUT /api/withdrawal_history {"withdrawalHistory":{"transactionId":N,"statusId":98}} -> code100 "Withdrawal is no longer available to be cancelled." for Rejected orders.
- read-only: /api/deposit_history returns rows with amounts/status if any; /api/get_balance,/api/balance,/api/customer_balance 404 (code101).
Scripts: data/tasks/75/i23186_exploit/exploit_race.py, exploit_multisession.py, exploit_cancel.py