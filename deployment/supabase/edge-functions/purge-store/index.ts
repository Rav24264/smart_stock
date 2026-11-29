import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const headers = {
  "Content-Type": "application/json",
  "Access-Control-Allow-Origin": "*",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const stages = new Set(["storage", "database", "accounts", "complete"]);
function adminKey(): string {
  return Deno.env.get("SB_SECRET_KEY") ??
    JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

// Each request performs one bounded phase/chunk. The durable SQL job is the source
// of truth; closing the app, a timeout or a Storage/Auth error never means success.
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
  const bearer = req.headers.get("Authorization")?.match(/^Bearer (.+)$/i)?.[1];
  if (!bearer) return reply(401, { error: "سجّل الدخول أولًا" });
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return reply(400, { error: "طلب غير صالح" });
  }
  if (
    !body || typeof body !== "object" || Array.isArray(body) ||
    Object.keys(body).some((key) => key !== "job_id") ||
    !("job_id" in body) || typeof body.job_id !== "string" ||
    !uuid.test(body.job_id)
  ) return reply(400, { error: "رقم عملية الحذف غير صالح" });
  const job = body.job_id;
  const deadline = AbortSignal.timeout(11000);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, adminKey(), {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      fetch: (input, init) => fetch(input, { ...init, signal: deadline }),
    },
  });
  let actor: string | undefined;
  let lease: string | undefined;
  let failed = false;
  let stage: string | undefined;
  try {
    // Always resolve the bearer with Auth; never decode and trust its payload.
    const { data: { user }, error: authError } = await admin.auth.getUser(
      bearer,
    );
    if (authError || !user) return reply(401, { error: "الجلسة غير صالحة" });
    actor = user.id;
    const { data: claim, error: claimError } = await admin.rpc(
      "claim_store_purge",
      { p_job: job, p_actor: actor },
    );
    if (claimError) {
      return reply(claimError.code === "42501" ? 403 : 409, {
        error: claimError.code === "42501"
          ? "هذه العملية لمالك النظام فقط"
          : "تعذر فتح عملية الحذف. حدّث القائمة وأعد المحاولة.",
      });
    }
    stage = claim?.stage;
    if (!stage || !stages.has(stage)) throw new Error("Invalid job state");
    if (stage === "complete") return reply(200, { stage, complete: true });
    if (claim.busy === true) {
      return reply(202, { stage, complete: false, busy: true });
    }
    if (!uuid.test(claim.lease) || !uuid.test(claim.store_id)) {
      throw new Error("Invalid deletion lease");
    }
    lease = claim.lease;
    const args = { p_job: job, p_actor: actor, p_lease: lease };
    if (stage === "storage") {
      const { data: paths, error } = await admin.rpc(
        "store_purge_objects",
        args,
      );
      if (error) throw error;
      const prefix = `${claim.store_id}/`;
      if (
        !Array.isArray(paths) || paths.length > 100 ||
        paths.some((path) =>
          typeof path !== "string" || !path.toLowerCase().startsWith(prefix)
        )
      ) throw new Error("Storage scope mismatch");
      if (paths.length) {
        // Storage.remove deletes actual objects. SQL metadata deletion is not used.
        const { error: removeError } = await admin.storage.from(
          "product-images",
        )
          .remove(paths);
        if (removeError) throw removeError;
      }
      const { data: next, error: advanceError } = await admin.rpc(
        "advance_store_purge_storage",
        { ...args, p_removed: paths.length },
      );
      if (advanceError) throw advanceError;
      if (next !== "storage" && next !== "database") {
        throw new Error("Invalid storage transition");
      }
      stage = next;
    } else if (stage === "database") {
      const { error } = await admin.rpc("purge_store_database", args);
      if (error) throw error;
      stage = "accounts";
    } else {
      const { data: accounts, error } = await admin.rpc(
        "prepare_store_purge_accounts",
        args,
      );
      if (error) throw error;
      if (
        !Array.isArray(accounts) || accounts.length > 4 ||
        accounts.some((id) => typeof id !== "string" || !uuid.test(id))
      ) throw new Error("Invalid account scope");
      for (const id of accounts) {
        const { error: authDeleteError } = await admin.auth.admin.deleteUser(
          id,
          false,
        );
        if (
          authDeleteError && authDeleteError.status !== 404 &&
          authDeleteError.code !== "user_not_found"
        ) throw authDeleteError;
        const { error: finishError } = await admin.rpc(
          "finish_store_purge_account",
          { ...args, p_user: id },
        );
        if (finishError) throw finishError;
      }
      const { data: complete, error: completeError } = await admin.rpc(
        "complete_store_purge",
        args,
      );
      if (completeError) throw completeError;
      if (complete === true) return reply(200, { stage: "complete", complete });
    }
    return reply(202, { stage, complete: false });
  } catch {
    failed = true;
    // Do not log tokens, identities, names, object paths or raw API errors.
    console.error("purge-store phase incomplete");
    return reply(503, {
      error: "لم يكتمل الحذف. حدّث القائمة ثم اضغط متابعة الحذف لإعادة المحاولة.",
      complete: false,
      stage,
    });
  } finally {
    if (lease && actor) {
      // A separate short deadline releases the job even when the phase timed out.
      try {
        const cleanup = createClient(
          Deno.env.get("SUPABASE_URL")!,
          adminKey(),
          {
            auth: { persistSession: false, autoRefreshToken: false },
            global: {
              fetch: (input, init) =>
                fetch(input, { ...init, signal: AbortSignal.timeout(2000) }),
            },
          },
        );
        await cleanup.rpc("release_store_purge", {
          p_job: job,
          p_actor: actor,
          p_lease: lease,
          p_failed: failed,
        });
      } catch {
        // An expired/fenced lease may not release a newer worker's lease.
        console.error("purge-store lease release deferred");
      }
    }
  }
}
Deno.serve(handler);
