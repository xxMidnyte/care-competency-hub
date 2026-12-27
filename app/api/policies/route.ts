import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireOrgMember, isUuid } from "@/lib/serverAuth";
import { policyStoragePath, pathBelongsToOrg } from "@/lib/policyFiles";

export async function GET(req: NextRequest) {
  const { searchParams } = new URL(req.url);

  const auth = await requireOrgMember(req, searchParams.get("orgId"), "staff");
  if (!auth.ok) return auth.response;

  const facilityId = searchParams.get("facilityId");
  const category = searchParams.get("category");
  const q = searchParams.get("q");
  const includeArchived = searchParams.get("includeArchived") === "true";

  try {
    let query = supabaseAdmin
      .from("policies")
      .select("*")
      .eq("org_id", auth.orgId)
      .order("title", { ascending: true });

    if (!includeArchived) query = query.eq("is_archived", false);

    if (facilityId && facilityId !== "all") {
      if (!isUuid(facilityId)) {
        return NextResponse.json({ error: "Invalid facilityId" }, { status: 400 });
      }
      query = query.eq("facility_id", facilityId);
    }

    if (category && category !== "All") query = query.eq("category", category);

    if (q) {
      // Strip characters that have meaning in a PostgREST .or() filter string
      // so user input can't inject extra filter clauses.
      const safe = q.replace(/[,()"'%*\\{}]/g, " ").trim().slice(0, 100);
      if (safe) {
        query = query.or(
          `title.ilike.%${safe}%,description.ilike.%${safe}%,tags.cs.{"${safe}"}`
        );
      }
    }

    const { data, error } = await query;
    if (error) {
      console.error("GET /api/policies error:", error);
      return NextResponse.json({ error: "Failed to load" }, { status: 500 });
    }
    return NextResponse.json({ policies: data ?? [] });
  } catch (err) {
    console.error("GET /api/policies exception:", err);
    return NextResponse.json({ error: "Unexpected error" }, { status: 500 });
  }
}

export async function POST(req: NextRequest) {
  try {
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
    }
    const { orgId, facilityId, title, description, fileUrl, category, tags } = body;

    const auth = await requireOrgMember(req, orgId, "manager");
    if (!auth.ok) return auth.response;

    if (typeof title !== "string" || !title.trim() || typeof fileUrl !== "string" || !fileUrl) {
      return NextResponse.json({ error: "Missing required fields" }, { status: 400 });
    }

    // fileUrl is a storage path (or legacy URL); it must live in the caller's org folder,
    // otherwise a manager could point a policy at another org's file.
    const filePath = policyStoragePath(fileUrl);
    if (!filePath || !pathBelongsToOrg(filePath, auth.orgId)) {
      return NextResponse.json({ error: "Invalid file reference" }, { status: 400 });
    }

    // A facility, if given, must belong to the caller's org.
    if (facilityId) {
      if (!isUuid(facilityId)) {
        return NextResponse.json({ error: "Invalid facilityId" }, { status: 400 });
      }
      const { data: fac } = await supabaseAdmin
        .from("facilities")
        .select("id")
        .eq("id", facilityId)
        .eq("org_id", auth.orgId)
        .maybeSingle();
      if (!fac) return NextResponse.json({ error: "Forbidden." }, { status: 403 });
    }

    const finalTags = Array.isArray(tags)
      ? tags.filter((t): t is string => typeof t === "string").slice(0, 20)
      : [];

    const { data, error } = await supabaseAdmin
      .from("policies")
      .insert({
        org_id: auth.orgId,
        facility_id: facilityId ?? null,
        title: title.trim().slice(0, 300),
        description: description ?? null,
        file_url: filePath,
        category: category ?? "Other",
        tags: finalTags,
        created_by: auth.userId, // from the verified session, not the body
      })
      .select("*")
      .single();

    if (error) {
      console.error("POST /api/policies error:", error);
      return NextResponse.json({ error: "Failed to create policy" }, { status: 500 });
    }
    return NextResponse.json({ policy: data }, { status: 201 });
  } catch (err) {
    console.error("POST /api/policies exception:", err);
    return NextResponse.json({ error: "Unexpected error" }, { status: 500 });
  }
}
