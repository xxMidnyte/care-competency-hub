// app/api/competencies/route.ts
import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { requireOrgMember } from "@/lib/serverAuth";

export async function POST(req: NextRequest) {
  try {
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return NextResponse.json({ error: "Invalid JSON body." }, { status: 400 });
    }

    const { title, description, roles, setting, risk, language, sections } = body;

    if (typeof title !== "string" || !title.trim() || !sections) {
      return NextResponse.json(
        { error: "Missing required fields (title/sections)." },
        { status: 400 }
      );
    }

    const rawOrgId = body.orgId ?? body.org_id;
    const auth = await requireOrgMember(req, rawOrgId, "manager");
    if (!auth.ok) return auth.response;

    const { data, error } = await supabaseAdmin
      .from("competency_templates")
      .insert({
        org_id: auth.orgId,
        title: title.trim().slice(0, 300),
        description: description || null,
        roles: Array.isArray(roles) ? roles : [],
        setting: setting || null,
        risk: risk || "Medium",
        language: language || "en",
        content: sections, // JSON/JSONB
      })
      .select("id")
      .single();

    if (error) {
      console.error("Competency insert error:", error);
      return NextResponse.json({ error: "Failed to save competency." }, { status: 500 });
    }

    return NextResponse.json({ id: data.id }, { status: 200 });
  } catch (err) {
    console.error("Unexpected /api/competencies error:", err);
    return NextResponse.json({ error: "Server error saving competency." }, { status: 500 });
  }
}
