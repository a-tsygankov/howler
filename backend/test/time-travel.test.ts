/// <reference types="@cloudflare/vitest-pool-workers" />
import { afterEach, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { env, SELF } from "cloudflare:test";
// The whole schema on the shared feedme2-db (legacy 0000-0017, renamed howler_*).
import baseline from "../migrations/0018_shared_db_baseline.sql?raw";
import { resetClock, setClock, TestClock } from "../src/clock.ts";

// Demonstrates the injectable-clock pattern (plan §3 / `src/clock.ts`).
// Each test installs a TestClock, advances it deterministically, and
// asserts the production code observes the new "now" — no real-time
// sleep, no flake. Pattern reusable for any time-driven invariant
// (token TTL, pair-code expiry, schedule next-fire, etc.).

const T0_MS = 1_700_000_000_000; // arbitrary anchor (2023-11-14 UTC)
const ONE_DAY_MS = 24 * 60 * 60 * 1000;

import { applyMigrationSql } from "./helpers/migrations.ts";

const applyMigrations = async () => {
  await applyMigrationSql(env.DB, [baseline]);
};

const reset = async () => {
  for (const t of [
    "howler_task_executions",
    "howler_occurrences",
    "howler_schedules",
    "howler_task_assignments",
    "howler_tasks",
    "howler_schedule_templates",
    "howler_task_results",
    "howler_labels",
    "howler_device_outbox",
    "howler_devices",
    "howler_login_qr_tokens",
    "howler_pending_pairings",
    "howler_auth_logs",
    "howler_push_subscriptions",
    "howler_avatars",
    "howler_users",
    "howler_homes",
  ]) {
    await env.DB.exec(`DELETE FROM ${t}`);
  }
};

beforeAll(applyMigrations);

let testClock: TestClock;
beforeEach(async () => {
  await reset();
  testClock = new TestClock(T0_MS);
  setClock(testClock);
});
afterEach(() => {
  resetClock();
});

const json = async (res: Response): Promise<Record<string, unknown>> =>
  (await res.json()) as Record<string, unknown>;

describe("UserToken expiry — fast-forward 30 days", () => {
  it("UserToken survives 7 days but expires after 30", async () => {
    // Mint a UserToken at T0.
    const setup = await SELF.fetch("https://t/api/auth/quick-setup", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: "{}",
    });
    expect(setup.status).toBe(201);
    const { token } = (await json(setup)) as { token: string };

    // T0 + 7d: token still works.
    testClock.advanceDays(7);
    const me1 = await SELF.fetch("https://t/api/auth/me", {
      method: "POST",
      headers: { authorization: `Bearer ${token}` },
    });
    expect(me1.status).toBe(200);

    // T0 + 31d: past the 30-day TTL → token rejected.
    testClock.advanceDays(24);
    const me2 = await SELF.fetch("https://t/api/auth/me", {
      method: "POST",
      headers: { authorization: `Bearer ${token}` },
    });
    expect(me2.status).toBe(401);
  });
});

describe("Pair code expiry — fast-forward past 3-min window", () => {
  it("/pair/check goes pending → expired without any sleep", async () => {
    const deviceId = "a".repeat(32);
    const start = await SELF.fetch("https://t/api/pair/start", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId, hwModel: "DIAL" }),
    });
    expect(start.status).toBe(200);

    // Immediately: still pending.
    const chk1 = await SELF.fetch("https://t/api/pair/check", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId }),
    });
    expect((await json(chk1))["status"]).toBe("pending");

    // T0 + 4 minutes: past the 180-second TTL.
    testClock.advanceMs(4 * 60 * 1000);
    const chk2 = await SELF.fetch("https://t/api/pair/check", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId }),
    });
    expect((await json(chk2))["status"]).toBe("expired");
  });
});

describe("login-qr token expiry — 60 second TTL", () => {
  it("token honoured within 60 s, rejected at 61 s", async () => {
    const deviceId = "b".repeat(32);
    // Pair a device (gives us a DeviceToken).
    const start = await SELF.fetch("https://t/api/pair/start", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId }),
    });
    const { pairCode } = (await json(start)) as { pairCode: string };
    await SELF.fetch("https://t/api/auth/quick-setup", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ pairCode }),
    });
    const chk = await SELF.fetch("https://t/api/pair/check", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId }),
    });
    const { deviceToken } = (await json(chk)) as { deviceToken: string };

    // Mint a one-shot QR token at T0+30m (well after pair, well within
    // DeviceToken's 365-day life).
    testClock.advanceMs(30 * 60 * 1000);
    const ltc = await SELF.fetch("https://t/api/auth/login-token-create", {
      method: "POST",
      headers: { authorization: `Bearer ${deviceToken}` },
    });
    const { token: qr } = (await json(ltc)) as { token: string };

    // 30 seconds later — still valid, exchange succeeds.
    testClock.advanceMs(30 * 1000);
    const ok = await SELF.fetch("https://t/api/auth/login-qr", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId, token: qr }),
    });
    expect(ok.status).toBe(200);

    // Mint another (the previous is now consumed) and let it run out.
    const ltc2 = await SELF.fetch("https://t/api/auth/login-token-create", {
      method: "POST",
      headers: { authorization: `Bearer ${deviceToken}` },
    });
    const { token: qr2 } = (await json(ltc2)) as { token: string };
    testClock.advanceMs(61 * 1000);
    const expired = await SELF.fetch("https://t/api/auth/login-qr", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId, token: qr2 }),
    });
    expect(expired.status).toBe(410);
  });
});

describe("clock sentinel — production code is wired", () => {
  // If a future PR re-introduces a raw Date.now() in production code,
  // this test catches it: every timestamp the API writes should match
  // the test clock to the second, never wall-clock time.
  it("a freshly-created task carries the test-clock createdAt", async () => {
    const setup = await SELF.fetch("https://t/api/auth/quick-setup", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: "{}",
    });
    const { token } = (await json(setup)) as { token: string };

    testClock.set(T0_MS + 5 * ONE_DAY_MS);
    const create = await SELF.fetch("https://t/api/tasks", {
      method: "POST",
      headers: {
        authorization: `Bearer ${token}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ title: "test-clock proof", kind: "ONESHOT" }),
    });
    const task = (await json(create)) as { createdAt: number };
    expect(task.createdAt).toBe(T0_MS + 5 * ONE_DAY_MS);
  });
});
