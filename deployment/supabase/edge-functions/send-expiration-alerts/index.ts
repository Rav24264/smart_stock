import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
const b64 = (input: Uint8Array) =>
  btoa(String.fromCharCode(...input)).replaceAll("+", "-").replaceAll("/", "_")
    .replaceAll("=", "");
const encode = (value: unknown) =>
  b64(new TextEncoder().encode(JSON.stringify(value)));
async function equalSecret(a: string, b: string): Promise<boolean> {
  const hash = async (v: string) =>
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(v)),
    );
  const [x, y] = await Promise.all([hash(a), hash(b)]);
  let difference = 0;
  for (let i = 0; i < x.length; i++) difference |= x[i] ^ y[i];
  return difference === 0;
}
async function accessToken(
  account: { client_email: string; private_key: string },
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const payload = `${encode({ alg: "RS256", typ: "JWT" })}.${
    encode({
      iss: account.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: "https://oauth2.googleapis.com/token",
      iat: now,
      exp: now + 3600,
    })
  }`;
  const pem = account.private_key.replace(
    /-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,
    "",
  );
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(payload),
  );
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${payload}.${b64(new Uint8Array(signature))}`,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error(`OAuth status ${response.status}`);
  return (await response.json()).access_token;
}
export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "POST required" });
  const expected = Deno.env.get("CRON_SHARED_SECRET");
  if (
    !expected || expected.length < 32 ||
    !await equalSecret(req.headers.get("x-cron-secret") ?? "", expected)
  ) return json(401, { error: "Unauthorized scheduler" });
  try {
    const account = JSON.parse(
      Deno.env.get("FCM_SERVICE_ACCOUNT_JSON") ?? "{}",
    );
    if (!account.project_id || !account.client_email || !account.private_key) {
      throw new Error("FCM credentials missing");
    }
    const key = Deno.env.get("SB_SECRET_KEY") ??
      JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").default ??
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const db = createClient(Deno.env.get("SUPABASE_URL")!, key!, {
      auth: { persistSession: false },
      global: {
        fetch: (input, init) =>
          fetch(input, { ...init, signal: AbortSignal.timeout(8000) }),
      },
    });
    const started = Date.now();
    const { error: enqueueError } = await db.rpc("enqueue_expiration_alerts");
    if (enqueueError) throw enqueueError;
    // Obtain credentials before claiming work; no queue lease is consumed on OAuth failure.
    const oauth = await accessToken(account);
    let sent = 0;
    let failed = 0;
    let claimed = 0;
    // At most 100 attempts, 25 per claim and five concurrent requests.
    // Stop claiming after 20s; already claimed work finishes before responding.
    while (claimed < 100 && Date.now() - started < 20000) {
      const { data: jobs, error } = await db.rpc(
        "claim_notification_deliveries",
        {
          p_limit: Math.min(25, 100 - claimed),
        },
      );
      if (error) throw error;
      if (!jobs?.length) break;
      claimed += jobs.length;
      let cursor = 0;
      const outcomes = await Promise.allSettled(
        Array.from({ length: Math.min(5, jobs.length) }, async () => {
          while (cursor < jobs.length) {
            const job = jobs[cursor++];
            let success = false;
            let invalid = false;
            let failure: string | null = null;
            try {
              const response = await fetch(
                `https://fcm.googleapis.com/v1/projects/${
                  encodeURIComponent(account.project_id)
                }/messages:send`,
                {
                  method: "POST",
                  headers: {
                    Authorization: `Bearer ${oauth}`,
                    "Content-Type": "application/json",
                  },
                  body: JSON.stringify({
                    message: {
                      token: job.token,
                      notification: { title: job.title, body: job.body },
                      data: {
                        route: job.kind && job.kind !== "expiry"
                          ? "/alerts?type=stock"
                          : "/alerts",
                        alert_id: job.alert_id,
                        kind: job.kind ?? "expiry",
                      },
                      android: {
                        priority: "HIGH",
                        ttl: "3600s",
                        collapse_key: job.alert_id,
                        notification: {
                          channel_id: job.kind && job.kind !== "expiry"
                            ? "stock"
                            : "expiry",
                          tag: job.alert_id,
                        },
                      },
                    },
                  }),
                  signal: AbortSignal.timeout(8000),
                },
              );
              const result = await response.json();
              success = response.ok;
              if (!success) {
                invalid =
                  result.error?.details?.some((d: { errorCode?: string }) =>
                    d.errorCode === "UNREGISTERED"
                  ) ?? false;
                failure = `FCM ${response.status} ${
                  result.error?.status ?? "error"
                }`;
              }
            } catch {
              failure = "Network timeout; retry scheduled";
            }
            const { error: finishError } = await db.rpc("finish_delivery", {
              p_id: job.delivery_id,
              p_attempt: job.attempt,
              p_success: success,
              p_error: failure,
              p_invalid_token: invalid,
            });
            if (finishError) throw finishError;
            if (success) sent++;
            else failed++;
          }
        }),
      );
      const rejected = outcomes.find((r) => r.status === "rejected");
      if (rejected?.status === "rejected") throw rejected.reason;
    }
    return json(200, { sent, failed, claimed });
  } catch (error) {
    console.error("expiration worker failed", {
      message: error instanceof Error ? error.message : "Database error",
    });
    return json(500, {
      error: "Worker failed; inspect logs and retry after fixing configuration",
    });
  }
}
Deno.serve(handler);
