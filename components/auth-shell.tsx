import type { ReactNode } from "react";
import { Logo, Wordmark } from "@/components/logo";
import { FormError } from "@/components/ui";

// Shared frame for the signed-out screens (forgot / reset password).
export function AuthShell({
  title,
  description,
  error,
  message,
  children,
}: {
  title: string;
  description?: string;
  error?: string;
  message?: string;
  children: ReactNode;
}) {
  return (
    <div className="dom-masthead min-h-screen flex items-center justify-center px-4">
      <div className="w-full max-w-sm">
        <div className="flex flex-col items-center text-center mb-7">
          <Logo className="w-11 h-11 mb-3" />
          <Wordmark className="text-2xl text-parchment-100" />
          <div className="mt-1.5 font-mono text-[10px] tracking-[0.22em] uppercase text-brass-400">
            Books &amp; Accounting
          </div>
        </div>
        <div className="bg-card rounded-md border border-border p-6 space-y-4">
          <div>
            <h1 className="font-display font-semibold text-lg text-foreground">{title}</h1>
            {description && <p className="text-sm text-muted-foreground mt-1">{description}</p>}
          </div>
          {error && <FormError message={error} />}
          {message && (
            <div className="rounded-md bg-success/10 border border-success/30 px-3 py-2 text-sm text-success">
              {message}
            </div>
          )}
          {children}
        </div>
      </div>
    </div>
  );
}
