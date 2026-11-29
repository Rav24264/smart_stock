import { loadHandler } from "./load_handler.ts";
const handler = await loadHandler(() =>
  import("../functions/send-expiration-alerts/index.ts")
);
const assert = (x: unknown, m: string) => {
  if (!x) throw new Error(m);
};
const response = (x: unknown, status = 200) =>
  new Response(JSON.stringify(x), {
    status,
    headers: { "Content-Type": "application/json" },
  });
Deno.env.set("SUPABASE_URL", "https://local-only.example.test");
Deno.env.set("SB_SECRET_KEY", "local-unit-test-not-real");
const secret = "local-unit-test-scheduler-secret-over-32-characters";
Deno.env.set("CRON_SHARED_SECRET", secret);
const pair = await crypto.subtle.generateKey(
  {
    name: "RSASSA-PKCS1-v1_5",
    modulusLength: 2048,
    publicExponent: new Uint8Array([1, 0, 1]),
    hash: "SHA-256",
  },
  true,
  ["sign", "verify"],
);
const exported = new Uint8Array(
  await crypto.subtle.exportKey("pkcs8", pair.privateKey),
);
Deno.env.set(
  "FCM_SERVICE_ACCOUNT_JSON",
  JSON.stringify({
    project_id: "local-test",
    client_email: "local@example.test",
    private_key: `-----BEGIN PRIVATE KEY-----\n${
      btoa(String.fromCharCode(...exported))
    }\n-----END PRIVATE KEY-----`,
  }),
);
const request = () =>
  new Request("https://edge.example.test", {
    method: "POST",
    headers: { "x-cron-secret": secret },
  });
function path(input: RequestInfo | URL) {
  return new URL(input instanceof Request ? input.url : String(input)).pathname;
}
Deno.test("worker drains several claims with at most five concurrent high priority sends", async () => {
  const original = globalThis.fetch;
  const pending = Array.from(
    { length: 160 },
    (_, i) => ({
      delivery_id: `delivery-${i}`,
      alert_id: `alert-${i}`,
      attempt: 1,
      token: `local-token-${i}`,
      title: "تنبيه صلاحية: حليب",
      body:
        "متبقٍ 5 أيام على انتهاء الصلاحية.\nالمنتج: حليب\nتاريخ الانتهاء: 2026/12/01",
    }),
  );
  let active = 0, max = 0, sent = 0, finished = 0, claims = 0;
  globalThis.fetch = async (input, init) => {
    const p = path(input);
    if (p === "/token") {
      return response({ access_token: "local-oauth-not-real" });
    }
    if (p.endsWith("/enqueue_expiration_alerts")) return response(160);
    if (p.endsWith("/claim_notification_deliveries")) {
      claims++;
      const limit = JSON.parse(String(init?.body)).p_limit;
      assert(limit <= 25, "claim too large");
      return response(pending.splice(0, limit));
    }
    if (p.endsWith("/messages:send")) {
      const body = JSON.parse(String(init?.body));
      assert(
        body.message.notification.title === "تنبيه صلاحية: حليب" &&
          body.message.notification.body ===
            "متبقٍ 5 أيام على انتهاء الصلاحية.\nالمنتج: حليب\nتاريخ الانتهاء: 2026/12/01",
        "Arabic detailed text changed in transit",
      );
      assert(
        body.message.android.priority === "HIGH",
        "notification priority missing",
      );
      assert(
        body.message.android.notification.channel_id === "expiry",
        "wrong channel",
      );
      assert(
        body.message.android.notification.tag === body.message.data.alert_id,
        "stable event tag required",
      );
      active++;
      max = Math.max(max, active);
      await new Promise((r) => setTimeout(r, 5));
      active--;
      sent++;
      return response({ name: "accepted" });
    }
    if (p.endsWith("/finish_delivery")) {
      const body = JSON.parse(String(init?.body));
      assert(
        body.p_success === true && body.p_attempt === 1,
        "completion fenced incorrectly",
      );
      finished++;
      return response(null);
    }
    throw new Error("Unexpected mocked route " + p);
  };
  try {
    const res = await handler(request());
    const result = await res.json();
    assert(res.status === 200, "worker failed");
    assert(
      result.sent === 100 && result.claimed === 100 && result.failed === 0,
      "wrong results",
    );
    assert(
      sent === 100 && finished === 100 && pending.length === 60 && claims >= 4,
      "backlog was not drained",
    );
    assert(max > 1 && max <= 5, "unbounded or serial processing");
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("OAuth failure consumes no delivery lease", async () => {
  const original = globalThis.fetch;
  let claimed = false;
  globalThis.fetch = async (input) => {
    const p = path(input);
    if (p.endsWith("/enqueue_expiration_alerts")) return response(0);
    if (p === "/token") return response({}, 401);
    claimed = true;
    throw new Error("Should not claim");
  };
  try {
    const res = await handler(request());
    assert(
      res.status === 500 && !claimed,
      "authentication failure consumed work",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("unregistered token is recorded as failed and removed through fenced completion", async () => {
  const original = globalThis.fetch;
  let claimed = false, removed = false;
  globalThis.fetch = async (input, init) => {
    const p = path(input);
    if (p === "/token") return response({ access_token: "local-oauth" });
    if (p.endsWith("/enqueue_expiration_alerts")) return response(1);
    if (p.endsWith("/claim_notification_deliveries")) {
      if (claimed) return response([]);
      claimed = true;
      return response([{
        delivery_id: "d",
        alert_id: "a",
        attempt: 2,
        token: "invalid-local",
        title: "Due",
        body: "Two days",
      }]);
    }
    if (p.endsWith("/messages:send")) {
      return response({
        error: {
          status: "NOT_FOUND",
          details: [{ errorCode: "UNREGISTERED" }],
        },
      }, 404);
    }
    if (p.endsWith("/finish_delivery")) {
      const b = JSON.parse(String(init?.body));
      removed = b.p_invalid_token === true && b.p_success === false &&
        b.p_attempt === 2;
      return response(null);
    }
    throw new Error("Unexpected route");
  };
  try {
    const res = await handler(request());
    const body = await res.json();
    assert(
      res.status === 200 && body.failed === 1 && body.sent === 0 && removed,
      "invalid device was not handled correctly",
    );
  } finally {
    globalThis.fetch = original;
  }
});

Deno.test("stock events use independent channel and route without losing detailed text", async () => {
  const original = globalThis.fetch;
  let claimed = false;
  let sent = false;
  globalThis.fetch = async (input, init) => {
    const p = path(input);
    if (p === "/token") return response({ access_token: "local-oauth" });
    if (p.endsWith("/enqueue_expiration_alerts")) return response(1);
    if (p.endsWith("/claim_notification_deliveries")) {
      if (claimed) return response([]);
      claimed = true;
      return response([{
        delivery_id: "s",
        alert_id: "stock-event",
        attempt: 1,
        token: "local-device",
        kind: "low_stock",
        title: "انخفاض المخزون: حليب",
        body: "الكمية المتاحة للبيع: 4 وحدات",
      }]);
    }
    if (p.endsWith("/messages:send")) {
      const m = JSON.parse(String(init?.body)).message;
      assert(
        m.android.notification.channel_id === "stock",
        "stock channel missing",
      );
      assert(
        m.data.route === "/alerts?type=stock" && m.data.kind === "low_stock",
        "wrong stock route",
      );
      assert(m.notification.body.includes("4 وحدات"), "quantity lost");
      sent = true;
      return response({ name: "accepted" });
    }
    if (p.endsWith("/finish_delivery")) return response(null);
    throw new Error("Unexpected request");
  };
  try {
    const r = await handler(request());
    assert(r.status === 200 && sent, "stock notification not sent");
  } finally {
    globalThis.fetch = original;
  }
});
