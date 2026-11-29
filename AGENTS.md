# Smart Stock — project instructions

- Build the Arabic RTL Android application in this repository. Use Material 3 and a bundled Arabic font.
- Use feature-first Clean Architecture: presentation depends on domain contracts; data implements them.
- Use Riverpod for dependency injection, asynchronous state and notifiers. Never call Supabase from widgets.
- Keep business rules in domain use cases and secure PostgreSQL functions. UI permission checks are only usability controls.
- Use repositories and adapters for Supabase, barcode scanning and Firebase. Do not add a separate backend.
- Do not use MCP or automatically change the production Supabase project. Deployment is manual.
- Never commit server secrets, service-account JSON, passwords, signing keys or real environment files.
- All tenant data must be protected by RLS; stock mutations must be atomic and audited. Sales require idempotency keys.
- Keep SQL, RPC argument names and Dart models consistent. Regenerate deployment SQL, migrations and Edge Function copies with tools/sync_deployment.py after changes.
- Preserve sales history; archive products. Never sell expired stock or allow negative quantities.
- Test meaningful changes. Report separately local tests, manual deployment readiness and real-service verification.
- Do not ship fake success responses, demo data or silent fallback functionality. Document unfinished or unverified behavior.
- Update Arabic deployment guides when configuration or schema changes.
