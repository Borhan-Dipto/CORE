-- Run after 0001..0011 migrations + tests on the same DB.
\set ON_ERROR_STOP 1
\set O '00000000-0000-0000-0000-00000000000a'
\set C '00000000-0000-0000-0000-00000000000d'
\set DC '10000000-0000-0000-0000-00000000da11'

select set_config('request.jwt.claim.sub', :'O', false), set_config('request.jwt.claim.email','owner@core.test', false);
set role authenticated;
insert into businesses (id, name) values (:'DC', 'DailyCo');
select enable_daily_accounting(:'DC');
select _expect((select accounting_mode from businesses where id = :'DC') = 'daily', 'business switched to daily mode');
select id as acc from business_accounts where business_id = :'DC' and name = 'Cash' \gset
select create_invitation(:'DC','c@core.test') as tok_c \gset

-- partner C joins, 60/40 split effective from day 1
select set_config('request.jwt.claim.sub', :'C', false), set_config('request.jwt.claim.email', 'c@core.test', false);
select accept_invitation(:'tok_c');
select set_config('request.jwt.claim.sub', :'O', false), set_config('request.jwt.claim.email', 'owner@core.test', false);
select set_profit_shares(:'DC', '2026-01-01', format('[{"user_id":"%s","percentage":60},{"user_id":"%s","percentage":40}]', :'O', :'C')::jsonb);

-- November: opening stock 20000, buy 40000 of cover, sell for 90000, ad spend 15000, agency 5000
select set_monthly_stock(:'DC', '2026-11-01', 20000, null);
select post_daily_entry(:'DC', '2026-11-05', :'acc', p_sales => 50000, p_cover_purchase => 25000, p_ad_expense => 10000) as g1 \gset
select post_daily_entry(:'DC', '2026-11-15', :'acc', p_sales => 40000, p_cover_purchase => 15000, p_ad_expense => 5000, p_agency_charge => 5000,
  p_cash_in => 2000, p_cash_withdrawal => 1000,
  p_investments => format('[{"partner_id":"%s","amount":3000}]', :'O')::jsonb,
  p_withdrawals => format('[{"partner_id":"%s","amount":1500}]', :'C')::jsonb) as g2 \gset

select _expect((select count(*) from financial_transactions where daily_entry_id = :'g1') = 3, 'entry 1 posted 3 rows (sales, cover, ad)');
select _expect((select count(*) from financial_transactions where daily_entry_id = :'g2') = 8, 'entry 2 posted 8 rows (sales,cover,ad,agency,cashin,cashout,invest,withdraw)');

-- stock_data_missing until closing stock entered
select profit_and_loss(:'DC', '2026-11-01', '2026-11-30') as pl1 \gset
select _expect((:'pl1'::jsonb->>'stock_data_missing')::boolean, 'stock missing flag true before closing stock set');
select _expect((:'pl1'::jsonb->>'revenue')::numeric = 90000, 'revenue = total sales (90000)');
select _expect((:'pl1'::jsonb->>'inventory_purchases')::numeric = 40000, 'cover purchase total = 40000');
select _expect((:'pl1'::jsonb->>'ad_spend')::numeric = 15000, 'ad spend total = 15000');
select _expect((:'pl1'::jsonb->>'operating_expenses')::numeric = 20000, 'opex = ad(15000)+agency(5000), excludes cover & cash-withdrawal');
select _expect((:'pl1'::jsonb->>'other_income')::numeric = 2000, 'other income = cash-in only (2000)');

-- set closing stock = 10000 -> COGS = 20000(open) + 40000(purchases) - 10000(close) = 50000
select set_monthly_stock(:'DC', '2026-11-01', null, 10000);
select profit_and_loss(:'DC', '2026-11-01', '2026-11-30') as pl2 \gset
select _expect(not (:'pl2'::jsonb->>'stock_data_missing')::boolean, 'stock missing flag clears once closing set');
select _expect((:'pl2'::jsonb->>'cogs')::numeric = 50000, 'cogs = opening+purchases-closing = 50000');
select _expect((:'pl2'::jsonb->>'gross_profit')::numeric = 40000, 'gross profit = revenue(90000)-cogs(50000) = 40000');
select _expect((:'pl2'::jsonb->>'net_profit')::numeric = 22000, 'net profit = gross(40000)-opex(20000)+other_income(2000) = 22000');

-- next month auto-opens with 10000 (this month's closing)
select _expect((select opening_value from monthly_stock where business_id = :'DC' and period_month = '2026-12-01') = 10000, 'next month opening auto-filled from this month''s closing');

-- cash account correctly reflects cash-in/out including the non-P&L cash withdrawal
select (select balance from account_balances(:'DC') where name = 'Cash') as cashbal \gset
select _expect(:'cashbal'::numeric = (50000+40000+2000+3000) - (25000+10000+15000+5000+5000+1000+1500),
  'cash balance reflects every line, including the non-expense cash withdrawal');

-- partner capital (unsettled profit isn't capital yet — only settle_profit credits it): O invested 3000, C withdrew 1500
select _expect((select balance from partner_capital(:'DC') where partner_id = :'O') = 3000, 'O capital = investment only (profit not yet settled)');
select _expect((select balance from partner_capital(:'DC') where partner_id = :'C') = -1500, 'C capital = -withdrawal only (profit not yet settled)');

-- reversing a whole daily entry undoes every line in it
select reverse_daily_entry(:'g2', 'typo, redo tomorrow');
select _expect((select count(*) from financial_transactions where daily_entry_id = :'g2' and status = 'posted') = 0, 'all lines of entry 2 reversed');
select profit_and_loss(:'DC', '2026-11-01', '2026-11-30') as pl3 \gset
select _expect((:'pl3'::jsonb->>'revenue')::numeric = 50000, 'revenue drops back to just entry 1 after reversal');

-- order-mode businesses are completely unaffected by the new dispatcher
select id as doven_acc from business_accounts where business_id = '10000000-0000-0000-0000-000000000001' and name = 'bKash' \gset
select profit_and_loss('10000000-0000-0000-0000-000000000001', '2026-10-01', '2026-10-31') as doven_pl \gset
select _expect((:'doven_pl'::jsonb ? 'stock_data_missing') = false, 'order-mode business P&L has no stock_data_missing key');

-- recurring bill: agency charge due on the 1st and 15th
select id as agencat from expense_categories where business_id = :'DC' and name ilike '%agency%' \gset
insert into recurring_bills (business_id, label, amount, category_id, days_of_month) values (:'DC', 'Agency fee', 4000, :'agencat', '{1,15}');
select due_recurring_bills(:'DC') as due1 \gset
select _expect(jsonb_array_length(:'due1'::jsonb) >= 0, 'due_recurring_bills runs without error');

-- permissions: a non-member cannot post a daily entry or touch stock
\set X '00000000-0000-0000-0000-00000000000e'
select set_config('request.jwt.claim.sub', :'X', false);
select _expect_fail(format($$select post_daily_entry(%L, '2026-11-20', %L, p_sales => 100)$$, :'DC', :'acc'), 'non-member cannot post a daily entry');
select _expect_fail(format($$select set_monthly_stock(%L, '2026-11-01', 1, 1)$$, :'DC'), 'non-member cannot set stock');
select set_config('request.jwt.claim.sub', :'O', false);

\echo ALL 0012 TESTS PASSED
