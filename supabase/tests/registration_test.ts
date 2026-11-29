import { loadHandler } from "./load_handler.ts";

const handler = await loadHandler(() =>
  import("../functions/register-store/index.ts")
);
function assert(value: unknown, message: string) {
  if (!value) throw new Error(message);
}
const response = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json" },
  });
Deno.env.set("SUPABASE_URL", "https://local-only.example.test");
Deno.env.set("SB_SECRET_KEY", "local-test-key-never-a-real-credential");
const userId = "00000000-0000-4000-8000-000000000088";
const request = (body: unknown) =>
  new Request("https://edge.example.test", {
    method: "POST",
    body: JSON.stringify(body),
  });
const valid = {
  full_name: "Store Owner",
  store_name: "Supermarket",
  email: "owner@example.test",
  password: "test-only-input-42",
};
Deno.test("registration rejects invalid password before any network call", async () => {
  const original = globalThis.fetch;
  globalThis.fetch = () => {
    throw new Error("unexpected request");
  };
  try {
    assert(
      (await handler(request({ ...valid, password: "short" }))).status === 400,
      "weak password accepted",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("public registration creates pending request only and never a store or admin", async () => {
  const original = globalThis.fetch;
  let attached = false;
  globalThis.fetch = async (input, init) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/rest/v1/rpc/allow_store_registration") return response(true);
    if (path === "/auth/v1/admin/users") {
      const body = JSON.parse(String(init?.body));
      assert(
        body.password === valid.password && body.email_confirm === true,
        "password auth expected",
      );
      assert(!body.app_metadata && !body.role, "privilege from client");
      return response({ id: userId, email: valid.email });
    }
    if (path === "/rest/v1/rpc/create_store_application") {
      const body = JSON.parse(String(init?.body));
      assert(
        body.p_user === userId && !("password" in body),
        "password leaked into application",
      );
      attached = true;
      return response("application-id");
    }
    throw new Error("Unexpected request " + path);
  };
  try {
    const result = await handler(
      request({ ...valid, role: "owner", status: "approved" }),
    );
    assert(result.status === 201 && attached, "registration failed");
    const body = await result.json();
    assert(
      body.status === "pending" && !body.password,
      "unsafe registration response",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("registration rate limit prevents Auth account creation", async () => {
  const original = globalThis.fetch;
  globalThis.fetch = async (input) => {
    assert(
      String(input).includes("allow_store_registration"),
      "unexpected Auth creation",
    );
    return response(false);
  };
  try {
    assert(
      (await handler(request(valid))).status === 429,
      "rate limit bypassed",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("application rollback compensates newly created Auth account", async () => {
  const original = globalThis.fetch;
  let removed = false;
  globalThis.fetch = async (input, init) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/rest/v1/rpc/allow_store_registration") return response(true);
    if (path === "/auth/v1/admin/users") {
      return response({ id: userId, email: valid.email });
    }
    if (path === "/rest/v1/rpc/create_store_application") {
      return response({ code: "23514", message: "test rejection" }, 400);
    }
    if (
      path === `/auth/v1/admin/users/${userId}` && init?.method === "DELETE"
    ) {
      removed = true;
      return response({ id: userId });
    }
    throw new Error("Unexpected request " + path);
  };
  try {
    assert(
      (await handler(request(valid))).status === 400 && removed,
      "missing account compensation",
    );
  } finally {
    globalThis.fetch = original;
  }
});
