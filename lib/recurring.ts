// Recurring run-rate helpers: monthly and annual equivalents of the
// recurring invoice (income) and recurring expense templates.

import type { SupabaseClient } from "@supabase/supabase-js";

const PER_YEAR: Record<string, number> = {
  weekly: 52,
  biweekly: 26,
  semimonthly: 24,
  monthly: 12,
  quarterly: 4,
  semiannually: 2,
  annually: 1,
};

export function annualEquivalent(amount: number, freq: string, interval = 1): number {
  const times = (PER_YEAR[freq] ?? 12) / Math.max(1, interval || 1);
  return amount * times;
}

export function monthlyEquivalent(amount: number, freq: string, interval = 1): number {
  return annualEquivalent(amount, freq, interval) / 12;
}

export type RunRateLine = {
  id: string;
  name: string;
  party: string | null;
  frequency: string;
  amount: number;
  monthly: number;
  annual: number;
  nextRun: string | null;
};

export type RunRate = {
  income: RunRateLine[];   // active recurring invoices
  pending: RunRateLine[];  // inactive recurring invoices with a future start (signed or proposed, not live yet)
  expenses: RunRateLine[]; // active recurring expenses
  totals: {
    incomeMonthly: number;
    incomeAnnual: number;
    pendingMonthly: number;
    pendingAnnual: number;
    expenseMonthly: number;
    expenseAnnual: number;
    netMonthly: number;
    netAnnual: number;
  };
};

type Row = {
  id: string;
  name: string;
  amount: number | string;
  frequency: string;
  interval_count: number | null;
  next_run_date: string | null;
  is_active: boolean;
  party: { name: string } | { name: string }[] | null;
};

function toLine(r: Row): RunRateLine {
  const amount = Number(r.amount);
  const annual = annualEquivalent(amount, r.frequency, r.interval_count ?? 1);
  const party = Array.isArray(r.party) ? r.party[0]?.name ?? null : r.party?.name ?? null;
  return {
    id: r.id,
    name: r.name,
    party,
    frequency: r.frequency,
    amount,
    monthly: annual / 12,
    annual,
    nextRun: r.next_run_date,
  };
}

const sum = (xs: RunRateLine[], k: "monthly" | "annual") => xs.reduce((s, x) => s + x[k], 0);

export async function getRunRate(supabase: SupabaseClient, today: string): Promise<RunRate> {
  const [{ data: inv }, { data: exp }] = await Promise.all([
    supabase
      .from("recurring_invoices")
      .select("id, name, amount, frequency, interval_count, next_run_date, is_active, party:contacts(name)")
      .order("amount", { ascending: false }),
    supabase
      .from("recurring_expenses")
      .select("id, name, amount, frequency, interval_count, next_run_date, is_active, party:contacts(name)")
      .eq("is_active", true)
      .order("amount", { ascending: false }),
  ]);

  const invRows = (inv ?? []) as Row[];
  const income = invRows.filter((r) => r.is_active).map(toLine);
  const pending = invRows
    .filter((r) => !r.is_active && r.next_run_date != null && r.next_run_date >= today)
    .map(toLine);
  const expenses = ((exp ?? []) as Row[]).map(toLine);

  const incomeMonthly = sum(income, "monthly");
  const incomeAnnual = sum(income, "annual");
  const expenseMonthly = sum(expenses, "monthly");
  const expenseAnnual = sum(expenses, "annual");

  return {
    income,
    pending,
    expenses,
    totals: {
      incomeMonthly,
      incomeAnnual,
      pendingMonthly: sum(pending, "monthly"),
      pendingAnnual: sum(pending, "annual"),
      expenseMonthly,
      expenseAnnual,
      netMonthly: incomeMonthly - expenseMonthly,
      netAnnual: incomeAnnual - expenseAnnual,
    },
  };
}
