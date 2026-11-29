import { loadHandler } from "./load_handler.ts";

const purge = await loadHandler(() =>
  import("../functions/purge-store/index.ts")
);
const job = "10000000-0000-4000-8000-000000000001";
const actor = "20000000-0000-4000-8000-000000000002";
const store = "30000000-0000-4000-8000-000000000003";
const lease = "40000000-0000-4000-8000-000000000004";
const account = "50000000-0000-4000-8000-000000000005";
const result = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json" },
  });
const request = (body: unknown = { job_id: job }) =>
  new Request("https://edge.example.test", {
    method: "POST",
    headers: {
      "Authorization": "Bearer test-user-session",
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
function assert(value: unknown, message: string) {
  if (!value) throw new Error(message);
}
Deno.env.set("SUPABASE_URL", "https://local-only.example.test");
Deno.env.set("SB_SECRET_KEY", "local-test-key-never-a-real-credential");
type Call = { path: string; body: Record<string, unknown>; method: string };
async function scenario(
  phase: string,
  route: (call: Call) => Response | undefined,
  run: (calls: Call[]) => Promise<void>,
) {
  const original = globalThis.fetch;
  const calls: Call[] = [];
  globalThis.fetch = async (input, init) => {
    const path = new URL(input instanceof Request ? input.url : String(input))
      .pathname;
    const body = typeof init?.body === "string" ? JSON.parse(init.body) : {};
    const call = { path, body, method: init?.method ?? "GET" };
    calls.push(call);
    const routed = route(call);
    if (routed) return routed;
    if (path === "/auth/v1/user") return result({ id: actor });
    if (path.endsWith("/claim_store_purge")) {
      assert(body.p_actor === actor, "actor must come from resolved Auth user");
      return result({ stage: phase, store_id: store, lease });
    }
    if (path.endsWith("/release_store_purge")) {
      assert(body.p_lease === lease, "release must use same fenced lease");
      return result(null);
    }
    throw new Error("Unexpected network operation: " + path);
  };
  try {
    await run(calls);
  } finally {
    globalThis.fetch = original;
  }
}

Deno.test("purge rejects absent bearer and forged actor before any side effect", async () => {
  await scenario("storage", () => {
    throw new Error("No network permitted");
  }, async (calls) => {
    assert(
      (await purge(new Request("https://edge.test", { method: "POST" })))
        .status === 401,
      "missing bearer accepted",
    );
    assert(
      (await purge(request({ job_id: job, p_actor: actor }))).status === 400,
      "forged actor accepted",
    );
    assert(calls.length === 0, "unauthorized side effect");
  });
});
Deno.test("valid Auth user without system-owner role cannot purge", async () => {
  await scenario(
    "storage",
    ({ path }) =>
      path.endsWith("/claim_store_purge")
        ? result({ code: "42501", message: "Forbidden" }, 403)
        : undefined,
    async (calls) => {
      assert((await purge(request())).status === 403, "role bypass");
      assert(calls.length === 2, "side effect after denied claim");
    },
  );
});
Deno.test("purge rejects a revoked Auth session", async () => {
  await scenario(
    "storage",
    ({ path }) =>
      path === "/auth/v1/user"
        ? result({ message: "Invalid token" }, 401)
        : undefined,
    async (calls) => {
      assert(
        (await purge(request())).status === 401,
        "revoked session accepted",
      );
      assert(calls.length === 1, "claim reached after revoked Auth");
    },
  );
});
Deno.test("storage purge uses real Storage remove API for exact tenant prefix", async () => {
  await scenario("storage", ({ path, body, method }) => {
    if (path.endsWith("/store_purge_objects")) {
      return result([`${store}/nested/one.jpg`, `${store}/two.jpg`]);
    }
    if (path === "/storage/v1/object/product-images") {
      assert(method === "DELETE", "SQL metadata removal used");
      assert(
        JSON.stringify(body.prefixes) === JSON.stringify([
          `${store}/nested/one.jpg`,
          `${store}/two.jpg`,
        ]),
        "wrong Storage scope",
      );
      return result([]);
    }
    if (path.endsWith("/advance_store_purge_storage")) {
      assert(body.p_removed === 2, "wrong chunk count");
      return result("database");
    }
  }, async (calls) => {
    const response = await purge(request());
    const data = await response.json();
    assert(
      response.status === 202 && !data.complete && data.stage === "database",
      "partial Storage deletion reported complete",
    );
    assert(calls.at(-1)?.body.p_failed === false, "lease not released");
  });
});
Deno.test("foreign Storage prefix is rejected before any file deletion", async () => {
  await scenario(
    "storage",
    ({ path }) =>
      path.endsWith("/store_purge_objects")
        ? result(["other-store/one.jpg"])
        : undefined,
    async (calls) => {
      assert((await purge(request())).status === 503, "foreign scope accepted");
      assert(!calls.some((c) => c.method === "DELETE"), "foreign file deleted");
      assert(calls.at(-1)?.body.p_failed === true, "failure not retained");
    },
  );
});
Deno.test("Storage failure keeps the job resumable and never advances database", async () => {
  await scenario("storage", ({ path }) => {
    if (path.endsWith("/store_purge_objects")) {
      return result([`${store}/one.jpg`]);
    }
    if (path === "/storage/v1/object/product-images") {
      return result({ message: "Storage unavailable", statusCode: 503 }, 503);
    }
  }, async (calls) => {
    const response = await purge(request());
    assert(
      response.status === 503 && !(await response.json()).complete,
      "storage failure hidden",
    );
    assert(
      !calls.some((c) => c.path.endsWith("/advance_store_purge_storage")),
      "database phase advanced after failure",
    );
  });
});
Deno.test("concurrent busy job returns progress without mutating anything", async () => {
  await scenario(
    "database",
    ({ path }) =>
      path.endsWith("/claim_store_purge")
        ? result({ stage: "database", busy: true })
        : undefined,
    async (calls) => {
      const response = await purge(request());
      assert(
        response.status === 202 && (await response.json()).busy,
        "busy job falsely completed",
      );
      assert(calls.length === 2, "busy worker mutated job");
    },
  );
});
Deno.test("database phase uses one fenced SQL transaction then returns accounts progress", async () => {
  await scenario("database", ({ path, body }) => {
    if (path.endsWith("/purge_store_database")) {
      assert(
        body.p_job === job && body.p_actor === actor && body.p_lease === lease,
        "missing transactional fencing",
      );
      return result(null);
    }
  }, async () => {
    const response = await purge(request());
    const data = await response.json();
    assert(
      response.status === 202 && data.stage === "accounts" && !data.complete,
      "accounts skipped",
    );
  });
});
Deno.test("Auth hard deletion is verified by SQL before reporting completion", async () => {
  await scenario("accounts", ({ path, body, method }) => {
    if (path.endsWith("/prepare_store_purge_accounts")) {
      return result([account]);
    }
    if (path === `/auth/v1/admin/users/${account}`) {
      assert(
        method === "DELETE" && body.should_soft_delete === false,
        "Auth account not permanently removed",
      );
      return result({ id: account });
    }
    if (path.endsWith("/finish_store_purge_account")) {
      assert(body.p_user === account, "wrong Auth account finalized");
      return result(null);
    }
    if (path.endsWith("/complete_store_purge")) return result(true);
  }, async (calls) => {
    const response = await purge(request());
    assert(
      response.status === 200 && (await response.json()).complete,
      "verified completion missing",
    );
    const finished = calls.findIndex((c) =>
      c.path.endsWith("/finish_store_purge_account")
    );
    const completed = calls.findIndex((c) =>
      c.path.endsWith("/complete_store_purge")
    );
    assert(finished > 0 && completed > finished, "verification skipped");
  });
});
Deno.test("already removed Auth account can resume after interrupted finalization", async () => {
  await scenario("accounts", ({ path }) => {
    if (path.endsWith("/prepare_store_purge_accounts")) {
      return result([account]);
    }
    if (path === `/auth/v1/admin/users/${account}`) {
      return result({ code: "user_not_found", message: "User not found" }, 404);
    }
    if (path.endsWith("/finish_store_purge_account")) return result(null);
    if (path.endsWith("/complete_store_purge")) return result(true);
  }, async () => {
    assert(
      (await purge(request())).status === 200,
      "idempotent Auth retry failed",
    );
  });
});
Deno.test("Auth failure never marks account or store complete", async () => {
  await scenario("accounts", ({ path }) => {
    if (path.endsWith("/prepare_store_purge_accounts")) {
      return result([account]);
    }
    if (path === `/auth/v1/admin/users/${account}`) {
      return result({ message: "Temporarily unavailable" }, 500);
    }
  }, async (calls) => {
    assert((await purge(request())).status === 503, "Auth failure hidden");
    assert(
      !calls.some((c) =>
        c.path.endsWith("/finish_store_purge_account") ||
        c.path.endsWith("/complete_store_purge")
      ),
      "unremoved identity finalized",
    );
  });
});
Deno.test("empty protected account chunk is not fake completion", async () => {
  await scenario("accounts", ({ path }) => {
    if (path.endsWith("/prepare_store_purge_accounts")) return result([]);
    if (path.endsWith("/complete_store_purge")) return result(false);
  }, async (calls) => {
    const response = await purge(request());
    assert(
      response.status === 202 && !(await response.json()).complete,
      "unfinished remaining accounts ignored",
    );
    assert(
      !calls.some((c) => c.method === "DELETE"),
      "protected account deleted",
    );
  });
});
Deno.test("completed job replay performs no additional deletion", async () => {
  await scenario("complete", () => undefined, async (calls) => {
    const response = await purge(request());
    assert(
      response.status === 200 && (await response.json()).complete,
      "completion replay failed",
    );
    assert(calls.length === 2, "completed job performed side effects");
  });
});
