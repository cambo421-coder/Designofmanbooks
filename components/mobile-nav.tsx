"use client";

import { useEffect, useState } from "react";
import { usePathname } from "next/navigation";
import { Sidebar } from "@/components/nav";

// Menu button + slide-in drawer with the full sidebar, for windows too
// narrow to show the sidebar (below the md breakpoint).
export function MobileNav({ email }: { email: string | null }) {
  const [open, setOpen] = useState(false);
  const pathname = usePathname();

  // Close after navigating.
  useEffect(() => setOpen(false), [pathname]);

  // Close on Escape, and stop the page behind from scrolling while open.
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("keydown", onKey);
    const prev = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.removeEventListener("keydown", onKey);
      document.body.style.overflow = prev;
    };
  }, [open]);

  return (
    <>
      <button
        type="button"
        onClick={() => setOpen(true)}
        aria-label="Open menu"
        aria-expanded={open}
        className="inline-flex items-center gap-2 rounded px-2 py-1.5 font-mono text-[10.5px] tracking-[0.1em] uppercase text-brass-400 hover:text-brass-300"
      >
        <svg viewBox="0 0 20 20" className="w-4 h-4" aria-hidden="true">
          <path d="M3 5h14M3 10h14M3 15h14" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
        </svg>
        Menu
      </button>

      {open && (
        <div className="fixed inset-0 z-50 md:hidden" role="dialog" aria-modal="true" aria-label="Navigation">
          <div className="absolute inset-0 bg-black/50" onClick={() => setOpen(false)} />
          <div className="dom-masthead absolute inset-y-0 left-0 w-[260px] max-w-[85vw] flex flex-col shadow-xl">
            <div className="flex items-center justify-between px-5 py-3.5 border-b border-parchment-200/[0.13]">
              <span className="font-mono text-[10px] tracking-[0.22em] uppercase text-brass-400">Menu</span>
              <button
                type="button"
                onClick={() => setOpen(false)}
                aria-label="Close menu"
                className="text-parchment-200/70 hover:text-parchment-200 text-xl leading-none px-1"
              >
                ×
              </button>
            </div>
            <div className="flex-1 overflow-y-auto">
              <Sidebar />
            </div>
            <div className="border-t border-parchment-200/[0.13] px-5 py-3.5">
              {email && <div className="text-[11.5px] text-parchment-200/50 truncate mb-2">{email}</div>}
              <form action="/auth/signout" method="post">
                <button className="font-mono text-[10.5px] tracking-[0.1em] uppercase text-brass-400 hover:text-brass-300">
                  Sign out
                </button>
              </form>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
