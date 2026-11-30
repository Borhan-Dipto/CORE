-- =====================================================================
-- CORE · Phase 6 · 0012 · Daily-entry accounting mode (per-business opt-in)
-- For a business that cannot track cost/price per unit sold (e.g. DovenBD),
-- P&L switches from per-order recognition to:
--   * one daily lump-sum entry (sales, cover purchase, ad spend, agency
--     charge, partner investment, cash in, withdrawals) instead of orders
--   * stock-based COGS = opening stock + period purchases − closing stock
-- Businesses left on accounting_mode = 'orders' (the default) are
-- completely unaffected — profit_and_loss() dispatches by mode.
-- =====================================================================

alter table public.businesses add column if not exists accounting_mode text not null default 'orders'
  check (accounting_mode in ('orders', 'daily'));

alter table public.financial_transactions add column if not exists daily_entry_id uuid;
alter table public.financial_transactions add column if not exists is_sales boolean not null default false;
-- cover-purchase stock outflow (counts toward stock-based COGS, never toward opex)
alter table public.financial_transactions add column if not exists is_cover_purchase boolean not null default false;
-- pure cash movement with no P&L effect at all (e.g. a generic cash withdrawal whose
-- actual use is already captured by another line, or not yet categorized)
alter table public.financial_transactions add column if not exists is_cash_only boolean not null default false;
alter table public.financial_transactions add column if not exists usd_amount numeric(14,2);
alter table public.financial_transactions add column if not exists exchange_rate numeric(10,4);
alter table public.financial_transactions add column if not exists recurring_bill_id uuid;
create index if not exists fin_txn_daily_entry on public.financial_transactions (daily_entry_id) where daily_entry_id is not null;

-- ---------- Monthly stock (for stock-based COGS) ----------
create table public.monthly_stock (
  id             uuid primary key default gen_random_uuid(),
  business_id    uuid not null references public.businesses (id) on delete restrict,
  period_month   date not null, -- always the 1st of the month
  opening_value  numeric(14,2),
  closing_value  numeric(14,2),
  note           text,
  created_by     uuid default auth.uid(),
  updated_at     timestamptz not null default now(),
  unique (business_id, period_month)
);
alter table public.monthly_stock enable row level security;
create policy stock_read   on public.monthly_stock for select using (public.can_read_business(business_id));
create policy stock_insert on public.monthly_stock for insert with check (public.can_write_business(business_id));
create policy stock_update on public.monthly_stock for update using (public.can_write_business(business_id)) with check (public.can_write_business(business_id));
grant select, insert, update on public.monthly_stock to authenticated;

-- Upsert this month's opening/closing stock value (owner/partner with write access).
-- Also auto-fills next month's opening with this month's closing when absent, so the
-- owner normally only ever has to type one number (the new closing stock) per month.
create or replace function public.set_monthly_stock(p_business uuid, p_month date, p_opening numeric, p_closing numeric, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_month date := date_trunc('month', p_month)::date;
begin
  if not public.can_write_business(p_business) then raise exception 'not_authorized'; end if;
  insert into monthly_stock (business_id, period_month, opening_value, closing_value, note, created_by, updated_at)
  values (p_business, v_month, p_opening, p_closing, nullif(trim(p_note), ''), auth.uid(), now())
  on conflict (business_id, period_month) do update
    set opening_value = coalesce(excluded.opening_value, monthly_stock.opening_value),
        closing_value = coalesce(excluded.closing_value, monthly_stock.closing_value),
        note = coalesce(excluded.note, monthly_stock.note), updated_at = now();

  if p_closing is not null then
    insert into monthly_stock (business_id, period_month, opening_value, created_by, updated_at)
    values (p_business, (v_month + interval '1 month')::date, p_closing, auth.uid(), now())
    on conflict (business_id, period_month) do update
      set opening_value = coalesce(monthly_stock.opening_value, excluded.opening_value), updated_at = now();
  end if;
end $$;

-- ---------- Recurring bills (e.g. agency service charge, twice a month) ----------
create table public.recurring_bills (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid not null references public.businesses (id) on delete restrict,
  label         text not null check (length(trim(label)) between 1 and 80),
  amount        numeric(14,2) not null check (amount > 0),
  category_id   uuid not null references public.expense_categories (id),
  days_of_month smallint[] not null,
  is_active     boolean not null default true,
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now()
);
alter table public.recurring_bills enable row level security;
create policy bill_read   on public.recurring_bills for select using (public.can_read_business(business_id));
create policy bill_insert on public.recurring_bills for insert with check (public.can_write_business(business_id));
create policy bill_update on public.recurring_bills for update using (public.can_write_business(business_id)) with check (public.can_write_business(business_id));
grant select, insert, update on public.recurring_bills to authenticated;

-- Still-unpaid bills whose due day has arrived, for this half-month window.
create or replace function public.due_recurring_bills(p_business uuid) returns jsonb
language sql stable set search_path = public as $$
  with today as (select (now() at time zone 'Asia/Dhaka')::date d),
  periods as (
    select rb.*, dom as due_day,
      case when dom <= 15 then date_trunc('month', (select d from today))::date
           else date_trunc('month', (select d from today))::date + interval '15 days' end as win_from,
      (date_trunc('month', (select d from today)) + make_interval(days => dom - 1))::date as due_date
    from recurring_bills rb, unnest(rb.days_of_month) dom where rb.business_id = p_business and rb.is_active
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'label', p.label, 'amount', p.amount, 'due_date', p.due_date, 'category_id', p.category_id,
      'overdue', p.due_date < (select d from today)
    ) order by p.due_date), '[]'::jsonb)
  from periods p
  where p.due_date <= (select d from today) + 3
    and not exists(select 1 from financial_transactions t where t.recurring_bill_id = p.id and t.status = 'posted'
                     and t.txn_date >= p.win_from and t.txn_date <= p.due_date + interval '14 days');
$$;

create or replace function public.pay_recurring_bill(p_bill uuid, p_account uuid, p_date date default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_bill recurring_bills; v_cat expense_categories; v_id uuid;
begin
  select * into v_bill from recurring_bills where id = p_bill;
  if not found then raise exception 'bill_not_found'; end if;
  if not public.can_write_business(v_bill.business_id) then raise exception 'not_authorized'; end if;
  select * into v_cat from expense_categories where id = v_bill.category_id;
  insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, category_id, category_name,
    is_advertising, title, recurring_bill_id)
  values (v_bill.business_id, 'expense', coalesce(p_date, (now() at time zone 'Asia/Dhaka')::date), v_bill.amount, p_account,
    v_bill.category_id, v_cat.name, coalesce(v_cat.is_advertising, false), v_bill.label, p_bill)
  returning id into v_id;
  return v_id;
end $$;

-- ---------- Daily lump-sum entry ----------
-- p_investments / p_withdrawals: jsonb array of {"partner_id": uuid, "amount": numeric}
create or replace function public.post_daily_entry(
  p_business uuid, p_date date, p_account uuid,
  p_sales numeric default 0, p_cover_purchase numeric default 0, p_ad_expense numeric default 0, p_agency_charge numeric default 0,
  p_cash_in numeric default 0, p_cash_withdrawal numeric default 0,
  p_investments jsonb default '[]', p_withdrawals jsonb default '[]', p_note text default null
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_group uuid := gen_random_uuid(); v_cat_cover uuid; v_cat_ad uuid; v_cat_agency uuid; v_row jsonb;
begin
  if not public.can_write_business(p_business) then raise exception 'not_authorized'; end if;
  if p_date is null or p_date > (now() at time zone 'Asia/Dhaka')::date + 1 then raise exception 'invalid_date'; end if;
  if p_account is null then raise exception 'account_required'; end if;
  if greatest(p_sales,0)+greatest(p_cover_purchase,0)+greatest(p_ad_expense,0)+greatest(p_agency_charge,0)
     +greatest(p_cash_in,0)+greatest(p_cash_withdrawal,0) <= 0
     and coalesce(jsonb_array_length(p_investments), 0) = 0 and coalesce(jsonb_array_length(p_withdrawals), 0) = 0
  then raise exception 'nothing_to_post'; end if;

  select id into v_cat_cover  from expense_categories where business_id = p_business and is_inventory limit 1;
  select id into v_cat_ad     from expense_categories where business_id = p_business and is_advertising limit 1;
  select id into v_cat_agency from expense_categories where business_id = p_business and name ilike '%agency%' limit 1;

  if p_sales > 0 then
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, title, is_sales, daily_entry_id)
    values (p_business, 'income', p_date, round(p_sales,2), p_account, coalesce(nullif(trim(p_note),''),'Daily sales'), true, v_group);
  end if;
  if p_cover_purchase > 0 then
    if v_cat_cover is null then raise exception 'cover_purchase_category_missing'; end if;
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, category_id, category_name, is_cover_purchase, daily_entry_id)
    select p_business, 'expense', p_date, round(p_cover_purchase,2), p_account, v_cat_cover, c.name, true, v_group from expense_categories c where c.id = v_cat_cover;
  end if;
  if p_ad_expense > 0 then
    if v_cat_ad is null then raise exception 'ad_category_missing'; end if;
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, category_id, category_name, is_advertising, daily_entry_id)
    select p_business, 'expense', p_date, round(p_ad_expense,2), p_account, v_cat_ad, c.name, true, v_group from expense_categories c where c.id = v_cat_ad;
  end if;
  if p_agency_charge > 0 then
    if v_cat_agency is null then raise exception 'agency_category_missing'; end if;
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, category_id, category_name, daily_entry_id)
    select p_business, 'expense', p_date, round(p_agency_charge,2), p_account, v_cat_agency, c.name, v_group from expense_categories c where c.id = v_cat_agency;
  end if;
  if p_cash_in > 0 then
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, title, daily_entry_id)
    values (p_business, 'income', p_date, round(p_cash_in,2), p_account, 'Cash in', v_group);
  end if;
  if p_cash_withdrawal > 0 then
    -- real cash out of the account, but no P&L effect (rule: a bare cash withdrawal is not itself an expense)
    insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, title, is_cash_only, daily_entry_id)
    values (p_business, 'expense', p_date, round(p_cash_withdrawal,2), p_account, 'Cash withdrawal', true, v_group);
  end if;
  for v_row in select * from jsonb_array_elements(coalesce(p_investments, '[]'))
  loop
    if (v_row->>'amount')::numeric > 0 then
      insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, partner_id, daily_entry_id)
      values (p_business, 'investment', p_date, round((v_row->>'amount')::numeric,2), p_account, (v_row->>'partner_id')::uuid, v_group);
    end if;
  end loop;
  for v_row in select * from jsonb_array_elements(coalesce(p_withdrawals, '[]'))
  loop
    if (v_row->>'amount')::numeric > 0 then
      insert into financial_transactions (business_id, txn_type, txn_date, amount, account_id, partner_id, daily_entry_id)
      values (p_business, 'withdrawal', p_date, round((v_row->>'amount')::numeric,2), p_account, (v_row->>'partner_id')::uuid, v_group);
    end if;
  end loop;
  return v_group;
end $$;

create or replace function public.reverse_daily_entry(p_daily_entry_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare v_txn financial_transactions;
begin
  for v_txn in select * from financial_transactions where daily_entry_id = p_daily_entry_id and status = 'posted' loop
    perform public.reverse_transaction(v_txn.id, p_reason);
  end loop;
end $$;

-- ---------- Mode-aware profit_and_loss ----------
alter function public.profit_and_loss(uuid, date, date) rename to profit_and_loss_orders;

create or replace function public.profit_and_loss_daily(p_business uuid, p_from date, p_to date) returns jsonb
language sql stable set search_path = public as $$
  with t as (select * from financial_transactions where business_id = p_business and status = 'posted' and txn_date between p_from and p_to),
  opex as (select * from t where txn_type = 'expense' and not is_cover_purchase and not is_cash_only),
  cover as (select * from t where txn_type = 'expense' and is_cover_purchase),
  stock_open as (select opening_value from monthly_stock where business_id = p_business and period_month = date_trunc('month', p_from)::date),
  stock_close as (select closing_value from monthly_stock where business_id = p_business and period_month = date_trunc('month', p_to)::date),
  v as (
    select coalesce((select sum(amount) from t where txn_type = 'income' and is_sales), 0) revenue,
           coalesce((select sum(amount) from cover), 0) cover_purchase,
           coalesce((select sum(amount) from opex), 0) opex,
           coalesce((select sum(amount) from opex where is_advertising), 0) ad_spend,
           coalesce((select sum(amount) from t where txn_type = 'income' and not is_sales), 0) other_income,
           (select opening_value from stock_open) opening, (select closing_value from stock_close) closing
  )
  select jsonb_build_object(
    'revenue', revenue, 'cogs', coalesce(opening,0) + cover_purchase - coalesce(closing,0), 'direct_costs', 0,
    'gross_profit', revenue - (coalesce(opening,0) + cover_purchase - coalesce(closing,0)),
    'operating_expenses', opex, 'ad_spend', ad_spend, 'other_income', other_income,
    'net_profit', revenue - (coalesce(opening,0) + cover_purchase - coalesce(closing,0)) - opex + other_income,
    'inventory_purchases', cover_purchase,
    'roas', case when ad_spend > 0 then round(revenue / ad_spend, 2) end,
    'stock_data_missing', opening is null or closing is null,
    'opex_by_category', coalesce((select jsonb_agg(x order by x.total desc) from (
        select category_name as name, sum(amount) total from opex group by 1) x), '[]'::jsonb),
    'allocations', coalesce((select jsonb_agg(jsonb_build_object('user_id', sh.user_id, 'percentage', sh.percentage,
        'amount', round((revenue - (coalesce(opening,0) + cover_purchase - coalesce(closing,0)) - opex + other_income) * sh.percentage / 100, 2)))
        from public.profit_shares_on(p_business, p_to) sh), '[]'::jsonb)
  ) from v;
$$;

create or replace function public.profit_and_loss(p_business uuid, p_from date, p_to date) returns jsonb
language plpgsql stable set search_path = public as $$
declare v_mode text;
begin
  select accounting_mode into v_mode from businesses where id = p_business;
  if v_mode = 'daily' then return public.profit_and_loss_daily(p_business, p_from, p_to); end if;
  return public.profit_and_loss_orders(p_business, p_from, p_to);
end $$;

-- Switch a business to daily-entry mode: seeds the two extra categories it needs.
create or replace function public.enable_daily_accounting(p_business uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.can_write_business(p_business) then raise exception 'not_authorized'; end if;
  update businesses set accounting_mode = 'daily' where id = p_business;
  insert into expense_categories (business_id, name, is_inventory) values (p_business, 'কভার ক্রয় (Cover Purchase)', true)
  on conflict (business_id, name) do nothing;
  insert into expense_categories (business_id, name) values (p_business, 'এজেন্সি সার্ভিস চার্জ (Agency Service Charge)')
  on conflict (business_id, name) do nothing;
end $$;

grant execute on function public.set_monthly_stock(uuid, date, numeric, numeric, text) to authenticated;
grant execute on function public.due_recurring_bills(uuid) to authenticated;
grant execute on function public.pay_recurring_bill(uuid, uuid, date) to authenticated;
grant execute on function public.post_daily_entry(uuid, date, uuid, numeric, numeric, numeric, numeric, numeric, numeric, jsonb, jsonb, text) to authenticated;
grant execute on function public.reverse_daily_entry(uuid, text) to authenticated;
grant execute on function public.enable_daily_accounting(uuid) to authenticated;
