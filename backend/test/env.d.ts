declare namespace Cloudflare {
  interface Env {
    DB: D1Database;
    AGENT_TOKEN: string;
    WATCH_TOKEN: string;
    TEST_MIGRATIONS: import("cloudflare:test").D1Migration[];
  }
  interface Exports {
    default: Fetcher;
  }
}
