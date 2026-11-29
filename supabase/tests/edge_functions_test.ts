import { loadHandler } from "./load_handler.ts";

const employee = await loadHandler(() =>
  import("../functions/create-employee/index.ts")
);
const worker = await loadHandler(() =>
  import("../functions/send-expiration-alerts/index.ts")
);

function assert(condition: unknown, message: string) {
  if (!condition) throw new Error(message);
}
const response = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json" },
  });
Deno.env.set("SUPABASE_URL", "https://local-only.example.test");
Deno.env.set("SB_SECRET_KEY", "local-test-key-never-a-real-credential");
Deno.env.set(
  "CRON_SHARED_SECRET",
  "local-unit-test-secret-at-least-32-characters",
);

Deno.test("create employee rejects missing user JWT without any network request", async () => {
  const original = globalThis.fetch;
  globalThis.fetch = () => {
    throw new Error("Unexpected network request");
  };
  try {
    assert(
      (await employee(
        new Request("https://edge.example.test", { method: "POST" }),
      )).status === 401,
      "expected 401",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("cron rejects missing or incorrect secret", async () => {
  for (const secret of ["", "incorrect"]) {
    const result = await worker(
      new Request("https://edge.example.test", {
        method: "POST",
        headers: { "x-cron-secret": secret },
      }),
    );
    assert(result.status === 401, "unauthorized scheduler accepted");
  }
});
Deno.test("functions reject non POST methods", async () => {
  assert(
    (await worker(new Request("https://edge.example.test"))).status === 405,
    "worker method",
  );
  assert(
    (await employee(new Request("https://edge.example.test"))).status === 405,
    "employee method",
  );
});
Deno.test("valid user without owner membership cannot create employee", async () => {
  const original = globalThis.fetch;
  let invitationCalled = false;
  globalThis.fetch = async (input) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/auth/v1/user") {
      return response({ id: "user", email: "employee@example.test" });
    }
    if (path === "/rest/v1/store_memberships") return response([]);
    invitationCalled = true;
    throw new Error("Unexpected path " + path);
  };
  try {
    const result = await employee(
      new Request("https://edge.example.test", {
        method: "POST",
        headers: {
          Authorization: "Bearer unit-test-session",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          store_id: "store",
          full_name: "Employee",
          email: "employee@example.test",
          password: "test-only-input-42",
          permissions: ["products.view"],
        }),
      }),
    );
    assert(result.status === 403, "expected owner-only rejection");
    assert(!invitationCalled, "email side effect occurred");
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("suspended or deleting store cannot create an Auth employee account", async () => {
  const original = globalThis.fetch;
  try {
    for (const lifecycle of ["suspended", "deleting"]) {
      let created = false;
      globalThis.fetch = async (input) => {
        const path =
          new URL(input instanceof Request ? input.url : String(input))
            .pathname;
        if (path === "/auth/v1/user") return response({ id: "owner" });
        if (path === "/rest/v1/store_memberships") {
          return response([{ id: "membership" }]);
        }
        if (path === "/rest/v1/stores") return response({ lifecycle });
        created = true;
        throw new Error("Unexpected Auth creation for frozen store");
      };
      const result = await employee(
        new Request("https://edge.example.test", {
          method: "POST",
          headers: {
            Authorization: "Bearer test-user",
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            store_id: "store",
            full_name: "Employee",
            email: "employee@example.test",
            password: "test-only-input-42",
            permissions: ["products.view"],
          }),
        }),
      );
      assert(
        result.status === 403 && !created,
        "frozen store created an Auth account",
      );
    }
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("owner cannot grant unknown or owner permission", async () => {
  const original = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/auth/v1/user") {
      return response({ id: "owner", email: "owner@example.test" });
    }
    if (path === "/rest/v1/store_memberships") {
      return response([{ id: "membership" }]);
    }
    if (path === "/rest/v1/stores") return response({ lifecycle: "active" });
    if (path === "/rest/v1/permissions") {
      return response([{ code: "products.view" }]);
    }
    throw new Error("Unexpected invitation side effect");
  };
  try {
    const result = await employee(
      new Request("https://edge.example.test", {
        method: "POST",
        headers: {
          Authorization: "Bearer unit-test-session",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          store_id: "store",
          full_name: "Employee",
          email: "employee@example.test",
          password: "test-only-input-42",
          permissions: ["owner"],
        }),
      }),
    );
    assert(result.status === 400, "unknown permission was accepted");
  } finally {
    globalThis.fetch = original;
  }
});

Deno.test("owner-created account uses employee-only attachment RPC", async () => {
  const original = globalThis.fetch;
  let attached = false;
  let invite = false;
  globalThis.fetch = async (input, init) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/auth/v1/user") {
      return response({ id: "owner", email: "owner@example.test" });
    }
    if (path === "/rest/v1/store_memberships") {
      return response([{ id: "membership" }]);
    }
    if (path === "/rest/v1/stores") return response({ lifecycle: "active" });
    if (path === "/rest/v1/permissions") {
      return response([{ code: "products.view" }]);
    }
    if (path === "/auth/v1/admin/users") {
      invite = true;
      const body = JSON.parse(String(init?.body));
      assert(
        body.password === "test-only-input-42" && body.email_confirm === true,
        "password account creation required",
      );
      return response({
        id: "00000000-0000-4000-8000-000000000099",
        email: "employee@example.test",
      });
    }
    if (path === "/rest/v1/rpc/attach_employee") {
      const body = JSON.parse(String(init?.body));
      assert(
        body.p_actor === "owner" &&
          body.p_user === "00000000-0000-4000-8000-000000000099",
        "wrong actor or user",
      );
      assert(body.role === undefined, "client-defined role accepted");
      attached = true;
      return response("new-membership");
    }
    throw new Error("Unexpected request " + path);
  };
  try {
    const result = await employee(
      new Request("https://edge.example.test", {
        method: "POST",
        headers: {
          Authorization: "Bearer unit-test-session",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          store_id: "store",
          full_name: "Employee",
          email: "employee@example.test",
          password: "test-only-input-42",
          permissions: ["products.view"],
        }),
      }),
    );
    assert(
      result.status === 201 && invite && attached,
      "invitation was not completed",
    );
  } finally {
    globalThis.fetch = original;
  }
});
Deno.test("database attachment failure compensates new Auth account", async () => {
  const original = globalThis.fetch;
  let cleaned = false;
  globalThis.fetch = async (input, init) => {
    const path =
      new URL(input instanceof Request ? input.url : String(input)).pathname;
    if (path === "/auth/v1/user") {
      return response({ id: "owner", email: "owner@example.test" });
    }
    if (path === "/rest/v1/store_memberships") {
      return response([{ id: "membership" }]);
    }
    if (path === "/rest/v1/stores") return response({ lifecycle: "active" });
    if (path === "/rest/v1/permissions") {
      return response([{ code: "products.view" }]);
    }
    if (path === "/auth/v1/admin/users") {
      return response({
        id: "00000000-0000-4000-8000-000000000099",
        email: "employee@example.test",
      });
    }
    if (path === "/rest/v1/rpc/attach_employee") {
      return response(
        { code: "23514", message: "test database rejection" },
        400,
      );
    }
    if (
      path === "/auth/v1/admin/users/00000000-0000-4000-8000-000000000099" &&
      init?.method === "DELETE"
    ) {
      cleaned = true;
      return response({ id: "00000000-0000-4000-8000-000000000099" });
    }
    throw new Error("Unexpected request " + path);
  };
  try {
    const result = await employee(
      new Request("https://edge.example.test", {
        method: "POST",
        headers: {
          Authorization: "Bearer unit-test-session",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          store_id: "store",
          full_name: "Employee",
          email: "employee@example.test",
          password: "test-only-input-42",
          permissions: ["products.view"],
        }),
      }),
    );
    assert(
      result.status === 400 && cleaned,
      "new invited user was not compensated",
    );
  } finally {
    globalThis.fetch = original;
  }
});
