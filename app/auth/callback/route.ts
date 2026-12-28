import { NextResponse, type NextRequest } from "next/server";
import type { EmailOtpType } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";

// Landing point for Supabase email links (password recovery).
// Handles both link styles:
//   ?code=...                      PKCE (default email template)
//   ?token_hash=...&type=recovery  works across devices (custom template)
export async function GET(request: NextRequest) {
  const url = request.nextUrl;
  const code = url.searchParams.get("code");
  const tokenHash = url.searchParams.get("token_hash");
  const type = url.searchParams.get("type") as EmailOtpType | null;
  const nextParam = url.searchParams.get("next") ?? "/";
  // Only allow same-site relative redirects.
  const next = nextParam.startsWith("/") && !nextParam.startsWith("//") ? nextParam : "/";

  const supabase = await createClient();
  let failed = true;

  if (tokenHash && type) {
    const { error } = await supabase.auth.verifyOtp({ token_hash: tokenHash, type });
    failed = !!error;
  } else if (code) {
    const { error } = await supabase.auth.exchangeCodeForSession(code);
    failed = !!error;
  }

  if (failed) {
    const msg =
      "That reset link is invalid or has expired, or was opened in a different browser. Request a new one below.";
    return NextResponse.redirect(new URL(`/forgot-password?error=${encodeURIComponent(msg)}`, url.origin));
  }
  return NextResponse.redirect(new URL(next, url.origin));
}
