// hooks/useOrg.tsx
"use client";

import { useUserContext } from "@/hooks/useUserContext";

/** The signed-in user's organization, role and features (see lib/features.ts). */
export function useOrg() {
  const { loading, context } = useUserContext();
  const org = context?.organization ?? null;

  return {
    loading,
    org,
    organizationId: org?.organizationId ?? null,
    role: org?.role ?? null,
  };
}
