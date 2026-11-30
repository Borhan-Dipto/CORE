import { Page, Notice } from "@/components/shell/Page";
import { Kpi } from "@/components/data/Kpi";
import { LedgerTable } from "@/components/data/LedgerTable";
import { MonthStepper, AllTimeToggle } from "@/components/data/MonthStepper";
import { InvestmentDialog, WithdrawalDialog } from "@/components/forms/finance";
import { Card } from "@/components/ui/card";
import { DocumentMenu } from "@/components/documents";
import { Avatar } from "@/components/ui/avatar";
import { loadBizPage } from "@/lib/bizpage";
import { getTransactions, type Txn } from "@/lib/workspace";
import { getBusiness } from "@/lib/session";
import { currentYm } from "@/lib/range";
import { fmtMoney, fmtNum } from "@/lib/i18n";

export const metadata = { title: "Capital" };

const CAP_TYPES = ["investment", "withdrawal", "profit_share"];

/** This period's flow per partner (0 at the start of a fresh month) — separate from the all-time balance, which never resets. */
function periodByPartner(rows: Txn[]) {
  const m = new Map<string, { invested: number; withdrawn: number; profitCredited: number }>();
  for (const r of rows) {
    if (r.status !== "posted" || !r.partner_id) continue;
    const e = m.get(r.partner_id) ?? { invested: 0, withdrawn: 0, profitCredited: 0 };
    if (r.txn_type === "investment") e.invested += r.amount;
    else if (r.txn_type === "withdrawal") e.withdrawn += r.amount;
    else if (r.txn_type === "profit_share") e.profitCredited += r.amount;
    m.set(r.partner_id, e);
  }
  return m;
}

export default async function CapitalPage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<Record<string, string>> }) {
  const { id } = await params;
  const sp = await searchParams;
  const business0 = await getBusiness(id);
  const isDaily = business0.accounting_mode === "daily";
  const ym = sp.ym ?? currentYm();
  // order-mode businesses keep the exact previous behaviour (always all-time); daily-mode defaults to the current month, browsable by month.
  const effectiveSp = sp.range ? sp : isDaily ? { range: "month_ym", ym } : { range: "all" };
  const p = await loadBizPage(id, effectiveSp);
  const { t, lang, members, range } = p;
  const isMonthView = isDaily && range.key === "month_ym";

  const rows = await getTransactions(id, range, { types: CAP_TYPES });
  const sinceInception = { invested: 0, withdrawn: 0, capital: 0 };
  members.forEach((m) => { sinceInception.invested += m.invested; sinceInception.withdrawn += m.withdrawn; sinceInception.capital += m.capital; });

  const period = periodByPartner(rows);
  const periodTotal = { invested: 0, withdrawn: 0, net: 0 };
  period.forEach((e) => { periodTotal.invested += e.invested; periodTotal.withdrawn += e.withdrawn; periodTotal.net += e.invested + e.profitCredited - e.withdrawn; });

  const total = isMonthView ? { invested: periodTotal.invested, withdrawn: periodTotal.withdrawn, capital: periodTotal.net } : sinceInception;

  return (
    <Page wide title={t.capital} actions={<>
      {isDaily && <MonthStepper t={t} lang={lang} ym={ym} />}
      {isDaily && <AllTimeToggle t={t} isAll={!isMonthView} ym={ym} />}
      {p.writable && <><WithdrawalDialog t={t} businessId={id} opts={p.opts} openKey="withdrawal" /><InvestmentDialog t={t} businessId={id} opts={p.opts} openKey="investment" /></>}
    </>}>
      {!p.writable && <Notice tone="info">{t.readOnlyNote}</Notice>}
      {isMonthView && <p className="-mt-2 text-xs text-muted-foreground">{t.thisMonthActivity}</p>}
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
        <Kpi label={t.invested} value={fmtMoney(total.invested, lang)} definition={t.kpiInvestmentsDef} />
        <Kpi label={t.withdrawn} value={fmtMoney(total.withdrawn, lang)} />
        <Kpi label={t.kpiCapital} value={fmtMoney(total.capital, lang)} definition={t.kpiCapitalDef} tone={total.capital < 0 ? "negative" : undefined} />
      </div>
      {isMonthView && <p className="-mt-3 text-xs text-muted-foreground">{t.capitalSinceInception}: <span className="tabular font-medium text-foreground">{fmtMoney(sinceInception.capital, lang)}</span></p>}
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
        {members.map((m) => {
          const pe = period.get(m.user_id) ?? { invested: 0, withdrawn: 0, profitCredited: 0 };
          const net = pe.invested + pe.profitCredited - pe.withdrawn;
          const hero = isMonthView ? net : m.capital;
          const pct = !isMonthView && sinceInception.capital > 0 ? Math.max(0, (m.capital / sinceInception.capital) * 100) : 0;
          return (
            <Card key={m.id} className="p-5">
              <div className="flex items-center gap-3">
                <Avatar name={m.name} seed={m.email} size="lg" />
                <div className="min-w-0 flex-1">
                  <p className="truncate font-semibold">{m.name}</p>
                  <p className="text-xs text-muted-foreground">{t.profitShare}: {m.percentage === null ? t.noSplit : `${fmtNum(m.percentage, lang)}%`}</p>
                </div>
                <DocumentMenu t={t} href={`/doc/statement/${id}?partner=${m.user_id}`} label={t.capitalStatement} variant="ghost" iconOnly />
              </div>
              <p className={`tabular mt-4 text-2xl font-semibold tracking-tight ${isMonthView && net < 0 ? "text-destructive" : ""}`}>{fmtMoney(hero, lang, isMonthView ? { sign: true } : {})}</p>
              {isMonthView
                ? <p className="mt-1 text-xs text-muted-foreground">{t.capitalSinceInception}: <span className="tabular font-medium text-foreground">{fmtMoney(m.capital, lang)}</span></p>
                : <>
                    <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-muted"><div className="h-full rounded-full bg-chart-1" style={{ width: `${pct}%` }} /></div>
                    <p className="mt-1 text-xs text-muted-foreground">{fmtNum(Math.round(pct), lang)}% {t.of} {t.kpiCapital.toLowerCase()}</p>
                  </>}
              <dl className="mt-4 grid grid-cols-3 gap-2 border-t border-border pt-3 text-xs">
                {[[t.invested, isMonthView ? pe.invested : m.invested], [t.profitCredited, isMonthView ? pe.profitCredited : m.profitCredited], [t.withdrawn, isMonthView ? pe.withdrawn : m.withdrawn]].map(([l, v]) => (
                  <div key={String(l)} className="min-w-0"><dt className="truncate text-muted-foreground">{l}</dt><dd className="tabular truncate font-medium">{fmtMoney(Number(v), lang, { compact: true })}</dd></div>
                ))}
              </dl>
            </Card>
          );
        })}
      </div>
      <div className="grid gap-3">
        <h2 className="text-[15px] font-semibold">{t.capitalHistory}</h2>
        <LedgerTable rows={rows} t={t} lang={lang} variant="capital" businessId={id} canWrite={p.writable} exportName="capital"
          accounts={p.accountNames} partners={p.partnerNames} emptyText={t.noCapital}
          emptyAction={p.writable ? <InvestmentDialog t={t} businessId={id} opts={p.opts} variant="outline" /> : undefined} />
      </div>
    </Page>
  );
}
