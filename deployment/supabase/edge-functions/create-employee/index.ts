import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const headers = {
  "Content-Type": "application/json",
  "Access-Control-Allow-Origin": "*",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });
function adminKey(): string {
  return Deno.env.get("SB_SECRET_KEY") ??
    JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, {
      headers: {
        ...headers,
        "Access-Control-Allow-Headers":
          "authorization, apikey, content-type, x-client-info",
      },
    });
  }
  if (req.method !== "POST") return reply(405, { error: "استخدم POST" });
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, adminKey(), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  let invitedUser: string | undefined;
  try {
    const bearer = req.headers.get("Authorization")?.match(/^Bearer (.+)$/i)
      ?.[1];
    if (!bearer) return reply(401, { error: "سجّل الدخول أولًا" });
    const { data: { user }, error: authError } = await admin.auth.getUser(
      bearer,
    );
    if (authError || !user) return reply(401, { error: "الجلسة غير صالحة" });
    const body = await req.json();
    const { store_id, full_name, email, password, permissions } = body;
    if (
      typeof store_id !== "string" || typeof full_name !== "string" ||
      full_name.trim().length < 2 || full_name.length > 120 ||
      typeof email !== "string" || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
      typeof password !== "string" || password.length < 12 ||
      password.length > 128 ||
      !Array.isArray(permissions) || permissions.length > 11 ||
      !permissions.every((p) => typeof p === "string")
    ) return reply(400, { error: "تحقق من بيانات الموظف" });
    const { data: owner, error: ownerError } = await admin.from(
      "store_memberships",
    ).select("id").eq("store_id", store_id).eq("user_id", user.id).eq(
      "role",
      "owner",
    ).eq("active", true).maybeSingle();
    if (ownerError || !owner) {
      return reply(403, { error: "هذه العملية للمالك فقط" });
    }
    const { data: store, error: storeError } = await admin.from("stores")
      .select("lifecycle").eq("id", store_id).maybeSingle();
    if (storeError || store?.lifecycle !== "active") {
      return reply(403, { error: "المتجر موقوف أو قيد الحذف" });
    }
    const { data: valid, error: validError } = await admin.from("permissions")
      .select("code");
    if (
      validError ||
      permissions.some((p: string) => !valid?.some((v) => v.code === p))
    ) return reply(400, { error: "صلاحيات غير صالحة" });
    const { data: invitation, error: inviteError } = await admin.auth.admin
      .createUser({
        email: email.trim().toLowerCase(),
        password,
        email_confirm: true,
        user_metadata: { full_name: full_name.trim() },
      });
    if (inviteError || !invitation.user) {
      return reply(409, {
        error:
          "تعذر إنشاء الموظف. تحقق من البريد وكلمة المرور وعدم وجود حساب سابق.",
      });
    }
    invitedUser = invitation.user.id;
    const { data: membership, error: attachError } = await admin.rpc(
      "attach_employee",
      {
        p_actor: user.id,
        p_store: store_id,
        p_user: invitedUser,
        p_name: full_name,
        p_email: email.trim().toLowerCase(),
        p_permissions: permissions,
      },
    );
    if (attachError) throw attachError;
    invitedUser = undefined;
    return reply(201, {
      membership_id: membership,
      message: "تم إنشاء حساب الموظف ويمكنه تسجيل الدخول",
    });
  } catch {
    if (invitedUser) {
      const { error: cleanup } = await admin.auth.admin.deleteUser(invitedUser);
      if (cleanup) {
        console.error(
          "Invitation compensation failed; review orphaned Auth user",
          { user_id: invitedUser },
        );
      }
    }
    console.error(
      "create-employee failed; review Auth and database configuration",
    );
    return reply(400, {
      error: "تعذر إنشاء الموظف. راجع السجل وصحح البيانات ثم أعد المحاولة.",
    });
  }
}
Deno.serve(handler);
