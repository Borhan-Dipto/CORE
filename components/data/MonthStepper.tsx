"use client";

import * as React from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/card";
import { shiftYm, currentYm } from "@/lib/range";
import { fmtMonth, type Lang, type Dict } from "@/lib/i18n";

/** Steps one calendar month at a time — the simple way to browse "previous month, the month before that…" without typing dates. */
export function MonthStepper({ t, lang, ym }: { t: Dict; lang: Lang; ym: string }) {
  const router = useRouter();
  const path = usePathname();
  const sp = useSearchParams();
  const now = currentYm();
  const isCurrent = ym === now;

  const go = (next: string) => {
    const q = new URLSearchParams(sp.toString());
    q.set("range", "month_ym"); q.set("ym", next); q.delete("from"); q.delete("to");
    router.push(`${path}?${q.toString()}`, { scroll: false });
  };

  return (
    <div className="flex items-center gap-1.5">
      <Button variant="outline" size="icon-sm" aria-label={t.prevMonth} onClick={() => go(shiftYm(ym, -1))}><ChevronLeft /></Button>
      <div className="flex min-w-[9rem] items-center justify-center gap-2 rounded-md border border-border px-3 py-1.5 text-sm font-medium">
        {fmtMonth(ym, lang)}
        {isCurrent ? <Badge variant="brand">{t.monthRunning}</Badge> : <Badge variant="neutral">{t.monthClosed}</Badge>}
      </div>
      <Button variant="outline" size="icon-sm" aria-label={t.nextMonth} disabled={isCurrent} onClick={() => go(shiftYm(ym, 1))}><ChevronRight /></Button>
    </div>
  );
}

/** A small link next to MonthStepper to see the running, never-reset all-time total instead of one month. */
export function AllTimeToggle({ t, isAll, ym }: { t: Dict; isAll: boolean; ym: string }) {
  const router = useRouter();
  const path = usePathname();
  const sp = useSearchParams();
  const go = (range: string) => {
    const q = new URLSearchParams(sp.toString());
    q.set("range", range);
    if (range === "month_ym") q.set("ym", ym); else q.delete("ym");
    q.delete("from"); q.delete("to");
    router.push(`${path}?${q.toString()}`, { scroll: false });
  };
  return isAll
    ? <Button variant="outline" size="sm" onClick={() => go("month_ym")}>{t.backToThisMonth}</Button>
    : <Button variant="ghost" size="sm" onClick={() => go("all")}>{t.allTime}</Button>;
}
