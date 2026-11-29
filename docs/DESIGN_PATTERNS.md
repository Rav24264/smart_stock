# Design choices

- Repository: domain contracts isolate UI/state from Supabase. SupabaseCatalogRepository maps persistence rows to Product/Batch; corresponding repositories cover Auth, Sales, Reports, Team and Settings.
- Dependency injection: Riverpod providers compose implementations, with test overrides for deterministic fakes and HTTP adapter tests.
- Adapter: FirebasePushRepository, scanner screen and PreferencesPendingSaleStore wrap external SDKs or platform services.
- Observer: Supabase Realtime emits store changes; Riverpod invalidates relevant cached resources. Periodic membership checks refresh permission changes even when deletion events are unavailable.
- Transaction script: security-definer SQL routines implement permission-checked business operations. All routines set a safe search_path and explicit EXECUTE grants. This is appropriate for atomic stock operations that must survive multiple clients.
- Sale allocation policy: server FEFO sorts eligible batches by expiry then UUID; an explicit batch parameter selects only the actual chosen batch. This is a deliberately small policy branch rather than unused strategy classes. The authoritative logic is never duplicated as a client deduction algorithm.

No screen is a database gateway. Form validation is usability; SQL checks and server permissions are mandatory regardless of UI. No success is fabricated when a network operation fails.
