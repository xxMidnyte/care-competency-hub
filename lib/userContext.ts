// lib/userContext.ts
import { supabase } from "@/lib/supabaseClient";
import { resolveFeatures, type FeatureFlags, type OrgFeatures } from "@/lib/features";

export type OrganizationRole = "dev" | "admin" | "manager" | "staff";

export type OrganizationContext = {
  organizationId: string;
  organizationName: string | null;
  role: OrganizationRole;
  isDevOrg: boolean;

  /** Resolved from organizations.feature_flags; check with hasFeature(). */
  features: OrgFeatures;
};

export type UserContext = {
  userId: string;
  email: string | null;
  organization: OrganizationContext | null;
};

export async function getUserContext(): Promise<UserContext | null> {
  // 1) Auth user (browser supabase client has the JWT)
  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError || !user) {
    console.error("getUserContext: auth error", userError);
    return null;
  }

  const userId = user.id;
  const email = user.email ?? null;

  // 2) Membership: just get org id + role, no joins
  const { data: membershipRows, error: memberError } = await supabase
    .from("organization_members")
    .select("organization_id, role")
    .eq("user_id", userId)
    .limit(1);

  if (memberError) {
    console.error("getUserContext: membership error", memberError);
    return {
      userId,
      email,
      organization: null,
    };
  }

  if (!membershipRows || membershipRows.length === 0) {
    // Logged-in but not attached to any org yet
    return {
      userId,
      email,
      organization: null,
    };
  }

  const membership = membershipRows[0] as {
    organization_id: string;
    role: OrganizationRole;
  };

  // 3) Load organization by id
  const { data: org, error: orgError } = await supabase
    .from("organizations")
    .select("id, name, is_dev_org, feature_flags")
    .eq("id", membership.organization_id)
    .maybeSingle();

  if (orgError || !org) {
    console.error("getUserContext: organization error", orgError);
    return {
      userId,
      email,
      organization: null,
    };
  }

  const isDevOrg = org.is_dev_org ?? false;

  const organizationContext: OrganizationContext = {
    organizationId: org.id,
    organizationName: org.name,
    role: membership.role,
    isDevOrg,
    features: resolveFeatures(org.feature_flags as FeatureFlags | null, isDevOrg),
  };

  return {
    userId,
    email,
    organization: organizationContext,
  };
}
