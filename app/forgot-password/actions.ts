"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

async function siteOrigin(): Promise<string> {
  if (process.env.NEXT_PUBLIC_SITE_URL) return process.env.NEXT_PUBLIC_SITE_URL.replace(/\/$/, "");
  const h = await headers();
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "localhost:3000";
  const proto = h.get("x-forwarded-proto") ?? (host.startsWith("localhost") ? "http" : "https");
  return `${proto}://${host}`;
}

export async function requestReset(formData: FormData) {
  const email = String(formData.get("email") ?? "").trim();
  if (!email) redirect(`/forgot-password?error=${encodeURIComponent("Enter your email.")}`);

  const supabase = await createClient();
  const { error } = await supabase.auth.resetPasswordForEmail(email, {
    redirectTo: `${await siteOrigin()}/auth/callback?next=/reset-password`,
  });

  // Rate limits are worth surfacing; anything else gets the same neutral
  // message so the form doesn't reveal which emails have accounts.
  if (error && /rate|seconds/i.test(error.message)) {
    redirect(`/forgot-password?error=${encodeURIComponent(error.message)}`);
  }
  redirect(
    `/forgot-password?message=${encodeURIComponent(
      "If that email has an account, a reset link is on its way. Open it on this device and browser."
    )}`
  );
}
