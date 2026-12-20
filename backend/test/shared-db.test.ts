/// <reference types="@cloudflare/vitest-pool-workers" />
// howler lives in the shared feedme2-db next to other apps' tables (Dec
// 2026 consolidation). Everything howler creates there must carry the
// howler_ prefix, or it could collide with (or be mistaken for) another
// app's: feedme2 has its own devices, firmware_releases, login_qr_tokens
// and pending_pairings.
import { beforeAll, describe, expect, it } from "vitest";
import { env } from "cloudflare:test";
import baseline from "../migrations/0018_shared_db_baseline.sql?raw";
import { applyMigrationSql } from "./helpers/migrations.ts";

describe("shared feedme2-db schema", () => {
  beforeAll(async () => {
    await applyMigrationSql(env.DB, [baseline]);
  });

  it("prefixes every table, index and trigger with howler_", async () => {
    const { results } = await env.DB.prepare(
      "SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%'",
    ).all<{ type: string; name: string }>();
    expect(results.length).toBeGreaterThan(40);
    expect(results.filter((r) => !r.name.startsWith("howler_"))).toEqual([]);
  });

  it("seeds the icon set and has the import marker", async () => {
    const icons = await env.DB.prepare("SELECT count(*) AS n FROM howler_icons").first<{ n: number }>();
    expect(icons?.n).toBe(20);
    const marker = await env.DB.prepare("SELECT count(*) AS n FROM howler_legacy_import").first<{ n: number }>();
    expect(marker?.n).toBe(0);
  });
});
