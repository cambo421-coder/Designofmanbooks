import Link from "next/link";
import { createClient } from "@/lib/supabase/server";
import { PageHeader, StatCard, Card, CardHeader, EmptyState, Badge } from "@/components/ui";
import { money, shortDate, todayISO, titleize } from "@/lib/format";
import { getRunRate, type RunRateLine } from "@/lib/recurring";

export const dynamic = "force-dynamic";

export default async function RecurringRunRatePage() {
  const supabase = await createClient();
  const rr = await getRunRate(supabase, todayISO());
  const t = rr.totals;

  return (
    <div>
      <PageHeader
        title="Recurring Run-Rate"
        description="What the business brings in and spends on a recurring basis, as monthly and annual equivalents. Built from the active recurring invoice and recurring expense templates."
      />

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
        <StatCard label="Recurring income / mo" value={money(t.incomeMonthly)} hint={`${money(t.incomeAnnual)} / yr`} tone="positive" />
        <StatCard label="Recurring expenses / mo" value={money(t.expenseMonthly)} hint={`${money(t.expenseAnnual)} / yr`} tone="muted" />
        <StatCard
          label="Net recurring / mo"
          value={money(t.netMonthly)}
          hint={`${money(t.netAnnual)} / yr`}
          tone={t.netMonthly >= 0 ? "positive" : "negative"}
        />
        <StatCard
          label="Pending / mo"
          value={money(t.pendingMonthly)}
          hint={`${money(t.pendingAnnual)} / yr once live`}
        />
      </div>

      <div className="space-y-6">
        <Section
          title="Recurring income"
          manageHref="/recurring-invoices"
          lines={rr.income}
          partyLabel="Client"
          empty="No active recurring invoices."
        />
        {rr.pending.length > 0 && (
          <Section
            title="Pending: not started yet"
            manageHref="/recurring-invoices"
            lines={rr.pending}
            partyLabel="Client"
            empty=""
            badge={<Badge tone="amber">Not in totals</Badge>}
          />
        )}
        <Section
          title="Recurring expenses"
          manageHref="/recurring"
          lines={rr.expenses}
          partyLabel="Vendor"
          empty="No active recurring expenses."
        />
      </div>
    </div>
  );
}

function Section({
  title,
  manageHref,
  lines,
  partyLabel,
  empty,
  badge,
}: {
  title: string;
  manageHref: string;
  lines: RunRateLine[];
  partyLabel: string;
  empty: string;
  badge?: React.ReactNode;
}) {
  const monthly = lines.reduce((s, l) => s + l.monthly, 0);
  const annual = lines.reduce((s, l) => s + l.annual, 0);
  return (
    <Card>
      <CardHeader
        title={title}
        action={
          <div className="flex items-center gap-3">
            {badge}
            <Link href={manageHref} className="text-sm text-muted-foreground hover:text-foreground">Manage</Link>
          </div>
        }
      />
      {lines.length === 0 ? (
        <EmptyState title={empty} />
      ) : (
        <table className="data">
          <thead>
            <tr>
              <th>Name</th>
              <th>{partyLabel}</th>
              <th>Billed</th>
              <th>Next</th>
              <th className="num">Monthly</th>
              <th className="num">Annual</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((l) => (
              <tr key={l.id}>
                <td>{l.name}</td>
                <td className="text-muted-foreground">{l.party ?? "—"}</td>
                <td className="text-muted-foreground">{money(l.amount)} {titleize(l.frequency).toLowerCase()}</td>
                <td className="whitespace-nowrap text-muted-foreground">{shortDate(l.nextRun)}</td>
                <td className="num tabular-nums">{money(l.monthly)}</td>
                <td className="num tabular-nums">{money(l.annual)}</td>
              </tr>
            ))}
            <tr className="font-semibold">
              <td colSpan={4}>Total</td>
              <td className="num tabular-nums">{money(monthly)}</td>
              <td className="num tabular-nums">{money(annual)}</td>
            </tr>
          </tbody>
        </table>
      )}
    </Card>
  );
}
