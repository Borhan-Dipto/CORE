import { Page } from "@/components/shell/Page";
import { ArchiveButton, BusinessEditForm, DeleteBusinessButton, EnableDailyModeButton } from "@/components/forms/core";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { getBusiness, getContext, getT, requireOwner } from "@/lib/session";
import { InvoiceSettingsForm } from "@/components/documents";
import { WebsiteSyncCard } from "@/components/forms/integration";
import { RecurringBillForm } from "@/components/forms/daily";

export const metadata = { title: "Settings" };

export default async function SettingsPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  await requireOwner();
  const { supabase } = await getContext();
  const [business, { t, lang }, { data: inv }, { data: integ }, { data: cats }] = await Promise.all([getBusiness(id), getT(),
    supabase.from("business_invoice_settings").select("logo_data, tagline, website, payment_info, policy_note, thank_you, signatory").eq("business_id", id).maybeSingle(),
    supabase.from("business_integrations").select("token_hint, created_at, last_event_at, events_count, orders_created, last_error, last_error_at").eq("business_id", id).maybeSingle(),
    supabase.from("expense_categories").select("id, name").eq("business_id", id).eq("is_active", true).order("name")]);
  const archived = business.status === "archived";
  return (
    <Page title={t.settings} className="max-w-3xl">
      <Card><CardHeader><CardTitle>{t.businessDetails}</CardTitle></CardHeader><CardContent><BusinessEditForm t={t} business={business} disabled={archived} /></CardContent></Card>
      <Card id="website"><CardHeader><CardTitle>{t.syncTitle}</CardTitle><CardDescription>{t.syncDesc}</CardDescription></CardHeader>
        <CardContent><WebsiteSyncCard t={t} lang={lang} businessId={id} integration={integ} disabled={archived} /></CardContent></Card>
      <Card id="invoice"><CardHeader><CardTitle>{t.invoiceSettings}</CardTitle><CardDescription>{t.invoiceSettingsHelp}</CardDescription></CardHeader>
        <CardContent><InvoiceSettingsForm t={t} businessId={id} settings={inv} disabled={archived} /></CardContent></Card>
      {business.accounting_mode === "daily" && (
        <Card id="bills"><CardHeader><CardTitle>{t.recurringBills}</CardTitle></CardHeader>
          <CardContent><RecurringBillForm t={t} businessId={id} categories={cats ?? []} /></CardContent></Card>
      )}
      {business.accounting_mode === "orders" && (
        <Card>
          <CardHeader><CardTitle>{t.dailyEntry}</CardTitle><CardDescription>{t.enableDailyModeDesc}</CardDescription></CardHeader>
          <CardContent><EnableDailyModeButton t={t} id={id} /></CardContent>
        </Card>
      )}
      <Card className={archived ? "" : "border-destructive/25"}>
        <CardHeader><CardTitle>{archived ? t.restoreBusiness : t.archiveBusiness}</CardTitle><CardDescription>{t.archiveHelp}</CardDescription></CardHeader>
        <CardContent><ArchiveButton t={t} id={id} archived={archived} /></CardContent>
      </Card>
      <Card className="border-destructive/40">
        <CardHeader><CardTitle className="text-destructive">{t.deleteZone}</CardTitle><CardDescription>{t.deleteZoneHelp}</CardDescription></CardHeader>
        <CardContent><DeleteBusinessButton t={t} id={id} name={business.name} /></CardContent>
      </Card>
    </Page>
  );
}
