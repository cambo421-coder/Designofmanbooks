"use server";

import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

export async function updatePassword(formData: FormData) {
  const password = String(formData.get("password") ?? "");
  const confirm = String(formData.get("confirm") ?? "");
  const back = (msg: string) => redirect(`/reset-password?error=${encodeURIComponent(msg)}`);

  if (password.length < 8) back("Use at least 8 characters.");
  if (password !== confirm) back("The two passwords don't match.");

  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    redirect(`/forgot-password?error=${encodeURIComponent("Your reset session expired. Request a new link.")}`);
  }

  const { error } = await supabase.auth.updateUser({ password });
  if (error) back(error.message);

  // Sign out so the new password is used on the next sign-in.
  await supabase.auth.signOut();
  redirect(`/login?message=${encodeURIComponent("Password updated. Sign in with your new password.")}`);
}
