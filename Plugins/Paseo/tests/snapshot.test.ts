import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { parseSnapshot, readUsage, snapshotPath } from "../server/snapshot.ts";

/** A file as the Mac app writes it. */
const written = {
  version: 1,
  updated_at: "2026-12-04T13:53:32Z",
  tokens: 2154270,
  percent_used: 28,
  is_real_quota: true,
  plan: "Max 5X",
  is_offline: false,
  tokens_per_minute: 0,
  resets_at: "2026-12-04T17:19:59Z",
  seven_day: [{ date: "2026-12-04", tokens: 242207 }],
  sources: [{ name: "Claude Code", tokens: 356617224 }],
  style: "matrix",
  leaderboard: { metric: "lines shipped", entries: [{ rank: 1, name: "Someone Else", value: 9, isYou: false }] },
};

test("the app's file becomes the figures the panel shows", () => {
  const result = parseSnapshot(JSON.stringify(written));
  assert.equal(result.state, "ready");
  assert.deepEqual(result.state === "ready" && result.usage, {
    updatedAt: "2026-12-04T13:53:32Z",
    tokens: 2154270,
    percentUsed: 28,
    isRealQuota: true,
    plan: "Max 5X",
    isOffline: false,
    tokensPerMinute: 0,
    resetsAt: "2026-12-04T17:19:59Z",
    sevenDay: [{ date: "2026-12-04", tokens: 242207 }],
    sources: [{ name: "Claude Code", tokens: 356617224 }],
  });
});

test("other people's names on the leaderboard do not leave the host", () => {
  assert.equal(JSON.stringify(parseSnapshot(JSON.stringify(written))).includes("Someone Else"), false);
});

test("an older file without tools or a reset time still reads", () => {
  const { sources, resets_at, ...older } = written;
  const result = parseSnapshot(JSON.stringify(older));
  assert.equal(result.state === "ready" && result.usage.resetsAt, null);
  assert.deepEqual(result.state === "ready" && result.usage.sources, []);
});

test("a share outside 0 to 100 is held to it", () => {
  const result = parseSnapshot(JSON.stringify({ ...written, percent_used: 140 }));
  assert.equal(result.state === "ready" && result.usage.percentUsed, 100);
});

test("a newer format, a damaged file and a missing one are told apart", async () => {
  assert.deepEqual(parseSnapshot(JSON.stringify({ ...written, version: 2 })), { state: "unreadable" });
  assert.deepEqual(parseSnapshot("{ not json"), { state: "unreadable" });
  const folder = await mkdtemp(join(tmpdir(), "lobsterone-paseo-"));
  try {
    assert.deepEqual(await readUsage(join(folder, "none.json")), { state: "absent" });
    await writeFile(join(folder, "screensaver.json"), JSON.stringify(written));
    assert.equal((await readUsage(join(folder, "screensaver.json"))).state, "ready");
  } finally {
    await rm(folder, { recursive: true });
  }
});

test("the file is looked for where the Mac app writes it", () => {
  assert.equal(snapshotPath("/Users/me"), "/Users/me/Library/Application Support/LobsterOne/screensaver.json");
});
