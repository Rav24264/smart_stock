import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const headers = {
  "Content-Type": "application/json",
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });
function adminKey(): string {
  return Deno.env.get("SB_SECRET_KEY") ??
    JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return reply(405, { error: "استخدم POST" });
  const key = adminKey();
  if (!key || !Deno.env.get("SUPABASE_URL")) {
    return reply(503, { error: "خدمة التسجيل غير مهيأة بعد" });
  }
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  let createdUser: string | undefined;
  try {
    const raw = await req.text();
    if (raw.length > 16000) {
      return reply(413, { error: "البيانات المرسلة أكبر من المسموح" });
    }
    const { full_name, store_name, email, password } = JSON.parse(raw);
    if (
      typeof full_name !== "string" || full_name.trim().length < 2 ||
      full_name.trim().length > 120 || typeof store_name !== "string" ||
      store_name.trim().length < 2 || store_name.trim().length > 120 ||
      typeof email !== "string" || email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim()) ||
      typeof password !== "string" || password.length < 12 ||
      password.length > 128
    ) {
      return reply(400, {
        error:
          "أدخل اسمك واسم المتجر وبريدًا صحيحًا وكلمة مرور من 12 إلى 128 حرفًا",
      });
    }
    const hash = async (s: string) =>
      Array.from(
        new Uint8Array(
          await crypto.subtle.digest(
            "SHA-256",
            new TextEncoder().encode(key + s),
          ),
        ),
      ).map((b) => b.toString(16).padStart(2, "0")).join("");
    const budgets: [string, number, number][] = [
      ["global", 100, 60],
      [
        await hash(
          "ip:" +
            (req.headers.get("x-forwarded-for")?.split(",")[0]?.trim().slice(
              0,
              128,
            ) ?? "unknown"),
        ),
        10,
        60,
      ],
      [await hash("email:" + email.trim().toLowerCase()), 3, 30],
    ];
    for (const [scope, limit, minutes] of budgets) {
      const { data, error } = await admin.rpc("allow_store_registration", {
        p_scope: scope,
        p_limit: limit,
        p_minutes: minutes,
      });
      if (error) throw error;
      if (!data) {
        return reply(429, { error: "محاولات التسجيل كثيرة. حاول مجددًا لاحقًا." });
      }
    }
    const { data, error } = await admin.auth.admin.createUser({
      email: email.trim().toLowerCase(),
      password,
      email_confirm: true,
      user_metadata: { full_name: full_name.trim() },
    });
    if (error || !data.user) {
      return reply(409, {
        error:
          "تعذر إنشاء الحساب. قد يكون البريد مسجلًا أو كلمة المرور غير مقبولة. جرّب تسجيل الدخول أو استعادة كلمة المرور.",
      });
    }
    createdUser = data.user.id;
    const { data: application, error: applicationError } = await admin.rpc(
      "create_store_application",
      {
        p_user: createdUser,
        p_name: full_name.trim(),
        p_store_name: store_name.trim(),
        p_email: email.trim().toLowerCase(),
      },
    );
    if (applicationError) throw applicationError;
    createdUser = undefined;
    return reply(201, {
      application_id: application,
      status: "pending",
      message: "تم إرسال طلبك، بانتظار الموافقة",
    });
  } catch {
    if (createdUser) {
      const { error } = await admin.auth.admin.deleteUser(createdUser);
      if (error) {
        console.error(
          "Registration compensation failed; inspect new Auth user",
          { user_id: createdUser },
        );
      }
    }
    // Never log the request body, password, API keys or access tokens.
    console.error(
      "register-store failed; inspect database configuration and Auth logs",
    );
    return reply(400, {
      error: "تعذر إرسال الطلب. تحقق من البيانات أو حاول لاحقًا.",
    });
  }
}
Deno.serve(handler);
