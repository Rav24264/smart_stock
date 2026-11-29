// Keep the real dashboard entrypoint unconditional. Capture its listener in
// tests so importing index.ts never opens a network socket or needs a test flag.
type Handler = (req: Request) => Promise<Response>;

export async function loadHandler(
  importer: () => Promise<{ handler: Handler }>,
): Promise<Handler> {
  const descriptor = Object.getOwnPropertyDescriptor(Deno, "serve");
  if (!descriptor) throw new Error("Deno.serve is unavailable");
  const listeners: Handler[] = [];
  Object.defineProperty(Deno, "serve", {
    configurable: true,
    enumerable: descriptor.enumerable,
    writable: true,
    value: (listener: Handler) => {
      listeners.push(listener);
    },
  });
  try {
    const module = await importer();
    if (listeners.length !== 1 || listeners[0] !== module.handler) {
      throw new Error(
        "Entrypoint must register its exported handler exactly once",
      );
    }
    return module.handler;
  } finally {
    Object.defineProperty(Deno, "serve", descriptor);
  }
}
