"use client";

import * as React from "react";
import { useActionState } from "react";
import { toast } from "sonner";
import { Plus, Trash2 } from "lucide-react";
import * as A from "@/app/actions";
import type { FormState } from "@/app/actions";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogTrigger } from "@/components/ui/overlay";
import { Field, Input } from "@/components/ui/form";
import { Select } from "@/components/ui/select";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/card";
import type { Opts } from "@/components/forms/finance";
import type { DueBill } from "@/lib/sales";
import type { Dict } from "@/lib/i18n";
import { fmtMoney, fmtDate, type Lang } from "@/lib/i18n";

const today = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Dhaka" }).format(new Date());
const init: FormState = {};

function Money({ label, name, defaultValue }: { label: string; name: string; defaultValue?: string }) {
  return (
    <Field label={`${label} (৳)`} htmlFor={`d-${name}`}>
      <Input id={`d-${name}`} name={name} inputMode="decimal" placeholder="0" pattern="[0-9০-৯.,]*" className="tabular" defaultValue={defaultValue} />
    </Field>
  );
}

/** Per-partner amount rows for investments / withdrawals inside the daily entry. */
function PartnerAmounts({ label, partners, rows, setRows }: {
  label: string; partners: Opts["partners"]; rows: { partner_id: string; amount: string }[]; setRows: (r: { partner_id: string; amount: string }[]) => void;
}) {
  return (
    <div className="grid gap-2">
      <div className="flex items-center justify-between">
        <span className="text-[13px] font-medium">{label}</span>
        <Button type="button" variant="ghost" size="sm" onClick={() => setRows([...rows, { partner_id: "", amount: "" }])}><Plus className="size-3.5" /></Button>
      </div>
      {rows.map((r, i) => (
        <div key={i} className="flex items-center gap-2">
          <Select className="flex-1" value={r.partner_id} onValueChange={(v) => setRows(rows.map((x, j) => (j === i ? { ...x, partner_id: v } : x)))}
            placeholder={label} options={partners.map((p) => ({ value: p.user_id, label: p.name }))} />
          <Input className="w-28 tabular" inputMode="decimal" placeholder="0" pattern="[0-9০-৯.,]*" value={r.amount}
            onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, amount: e.target.value } : x)))} />
          <Button type="button" variant="ghost" size="icon-sm" onClick={() => setRows(rows.filter((_, j) => j !== i))}><Trash2 className="size-3.5 text-muted-foreground" /></Button>
        </div>
      ))}
    </div>
  );
}

export function DailyEntryDialog({ t, businessId, opts }: { t: Dict; businessId: string; opts: Opts }) {
  const [open, setOpen] = React.useState(false);
  const [key, setKey] = React.useState(0);
  return (
    <Dialog open={open} onOpenChange={(o) => { setOpen(o); if (o) setKey((k) => k + 1); }}>
      <DialogTrigger asChild><Button><Plus /> {t.addDailyEntry}</Button></DialogTrigger>
      <DialogContent title={t.dailyEntry} description={t.dailyEntryDesc} className="sm:max-w-lg">
        <DailyEntryForm key={key} t={t} businessId={businessId} opts={opts} onDone={() => setOpen(false)} />
      </DialogContent>
    </Dialog>
  );
}

function DailyEntryForm({ t, businessId, opts, onDone }: { t: Dict; businessId: string; opts: Opts; onDone: () => void }) {
  const [state, run, pending] = useActionState(A.postDailyEntry, init);
  const [investments, setInvestments] = React.useState<{ partner_id: string; amount: string }[]>([]);
  const [withdrawals, setWithdrawals] = React.useState<{ partner_id: string; amount: string }[]>([]);
  React.useEffect(() => { if (state.ok) { toast.success(state.ok); onDone(); } }, [state.at]); // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <form action={run} className="grid gap-4 max-h-[70vh] overflow-y-auto pr-1">
      <input type="hidden" name="business_id" value={businessId} />
      <input type="hidden" name="investments" value={JSON.stringify(investments.filter((r) => r.partner_id && r.amount))} />
      <input type="hidden" name="withdrawals" value={JSON.stringify(withdrawals.filter((r) => r.partner_id && r.amount))} />
      <Field label={t.date} htmlFor="d-date"><Input id="d-date" name="date" type="date" required defaultValue={today()} max={today()} /></Field>
      <div className="grid grid-cols-2 gap-3">
        <Money label={t.totalSales} name="sales" />
        <Money label={t.coverPurchase} name="cover_purchase" />
        <Money label={t.adExpense} name="ad_expense" />
        <Money label={t.agencyCharge} name="agency_charge" />
        <Money label={t.cashIn} name="cash_in" />
        <Money label={t.cashWithdrawal} name="cash_withdrawal" />
      </div>
      <PartnerAmounts label={t.partnerInvestments} partners={opts.partners} rows={investments} setRows={setInvestments} />
      <PartnerAmounts label={t.partnerWithdrawals} partners={opts.partners} rows={withdrawals} setRows={setWithdrawals} />
      <Field label={t.account_} htmlFor="d-acc">
        <Select id="d-acc" name="account_id" required placeholder={t.account_} defaultValue={opts.accounts.find((a) => a.is_active)?.id}
          options={opts.accounts.filter((a) => a.is_active).map((a) => ({ value: a.id, label: a.name }))} />
      </Field>
      <Field label={t.notePh} htmlFor="d-note" optional={t.optional}><Input id="d-note" name="note" maxLength={160} /></Field>
      {state.error && <p role="alert" className="rounded-md border border-destructive/25 bg-destructive-soft px-3 py-2 text-[13px] text-destructive">{state.error}</p>}
      <div className="flex flex-col-reverse gap-2 pt-1 sm:flex-row sm:justify-end">
        <Button type="button" variant="outline" onClick={onDone}>{t.cancel}</Button>
        <Button type="submit" loading={pending}>{t.addDailyEntry}</Button>
      </div>
    </form>
  );
}

export function StockEntryForm({ t, businessId, month, opening, closing }: { t: Dict; businessId: string; month: string; opening: number | null; closing: number | null }) {
  const [state, run, pending] = useActionState(A.setMonthlyStock, init);
  React.useEffect(() => { if (state.ok) toast.success(state.ok); }, [state.at]); // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <form action={run} className="grid gap-3 sm:grid-cols-3">
      <input type="hidden" name="business_id" value={businessId} />
      <input type="hidden" name="month" value={month} />
      <Money label={t.openingStock} name="opening" defaultValue={opening == null ? "" : String(opening)} />
      <Money label={t.closingStock} name="closing" defaultValue={closing == null ? "" : String(closing)} />
      <div className="flex items-end"><Button type="submit" loading={pending} className="w-full">{t.save}</Button></div>
      {state.error && <p role="alert" className="col-span-3 text-[13px] text-destructive">{state.error}</p>}
    </form>
  );
}

export function RecurringBillForm({ t, businessId, categories }: { t: Dict; businessId: string; categories: { id: string; name: string }[] }) {
  const [state, run, pending] = useActionState(A.createRecurringBill, init);
  React.useEffect(() => { if (state.ok) toast.success(state.ok); }, [state.at]); // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <form action={run} className="grid gap-3 sm:grid-cols-2">
      <input type="hidden" name="business_id" value={businessId} />
      <Field label={t.billLabel} htmlFor="b-label"><Input id="b-label" name="label" required maxLength={80} /></Field>
      <Money label={t.billAmount} name="amount" />
      <Field label={t.category} htmlFor="b-cat"><Select id="b-cat" name="category_id" required placeholder={t.category} options={categories.map((c) => ({ value: c.id, label: c.name }))} /></Field>
      <Field label={t.billDays} htmlFor="b-days"><Input id="b-days" name="days_of_month" required placeholder="1,15" /></Field>
      <div className="sm:col-span-2"><Button type="submit" loading={pending}><Plus /> {t.addBill}</Button></div>
      {state.error && <p role="alert" className="sm:col-span-2 text-[13px] text-destructive">{state.error}</p>}
    </form>
  );
}

export function DueBillsCard({ t, lang, businessId, bills, accountId }: { t: Dict; lang: Lang; businessId: string; bills: DueBill[]; accountId?: string }) {
  const [pending, startTransition] = React.useTransition();
  const pay = (id: string) => startTransition(async () => {
    const r = await A.payRecurringBillAction(id, businessId, accountId ?? "");
    if (r.error) toast.error(r.error); else toast.success(r.ok ?? t.savedOk);
  });
  if (!bills.length) return null;
  return (
    <Card>
      <CardHeader><CardTitle>{t.dueBills}</CardTitle></CardHeader>
      <CardContent className="grid gap-2">
        {bills.map((b) => (
          <div key={b.id} className="flex items-center gap-3 rounded-lg border border-border p-3">
            <div className="min-w-0 flex-1">
              <p className="truncate text-sm font-medium">{b.label}</p>
              <p className="text-xs text-muted-foreground">{fmtDate(b.due_date, lang)} {b.overdue && <Badge variant="destructive">{t.overdue}</Badge>}</p>
            </div>
            <span className="tabular text-sm font-semibold">{fmtMoney(b.amount, lang)}</span>
            <Button type="button" size="sm" loading={pending} onClick={() => pay(b.id)}>{t.markPaid}</Button>
          </div>
        ))}
      </CardContent>
    </Card>
  );
}
