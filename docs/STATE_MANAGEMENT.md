# Riverpod state — 1.2.0

Provider is used for DI, configuration, routing and a stable store-access scope (user/store/active/owner/sorted permissions). Auth identity selects the user ID, so token refresh events for the same user do not restart membership/data queries. Membership rechecks every 60 seconds and on resume; account status polls every 20 seconds only while pending, otherwise 60. Auth roles are verified from the service, not persisted as an offline authorization decision.

CachedQuery AsyncNotifiers manage products, batches, dashboard, employees, alerts and settings. SnapshotCache deduplicates in-flight reads and holds bounded per-project/user/store/access snapshots. Products, batches, dashboard and settings can persist for 24 hours; employee/alert results are memory-only. Cached data completes .future immediately, and .revalidated signals completion of background refresh for tests/pull-to-refresh. Transient read failure retains data with a visible status; permission denial evicts it. Switching accounts clears snapshots and advances the session generation, preventing late writes. Read retries are explicit, bounded by a 12-second deadline, rather than an automatic retry/loading cycle.

StreamProviders handle Auth, debounced Realtime, cache status and notification errors. Realtime bursts coalesce for 500ms and invalidate store data without invalidating membership. FutureProviders remain for verified membership/account, application review, reports and push state. Notifiers own theme, search, report filters and notification routing.

The cart remains an AsyncNotifier with durable pending-sale storage. It persists the exact UUID and payload before calling the server; uncertain failures preserve the locked request for idempotent verification. Disk read-cache cleanup does not delete pending sales. Stock and final prices are always rechecked by SQL. Permission changes and account identity are isolated from cached presentation data.

BootstrapApp renders the rotating brand immediately while SDK initialization is pending, with a 15-second retry state that reuses an in-flight initialization. StartupSplash respects reduced motion. AsyncPanel preserves results during manual refresh and uses static placeholders for initial data reads. Query reloads across access/filter identities do not display results as if they belonged to a new scope.

See PERFORMANCE_CACHE_AR.md and tests/loading_cache_test.dart. No generation package or separate backend is required.
