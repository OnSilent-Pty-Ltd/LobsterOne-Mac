import assert from "node:assert/strict";
import { test } from "node:test";
import { formatDuration, formatPercent, formatTokens, isStale, shares, weekday } from "../shared/format.ts";

test("tokens read in the largest unit that fits", () => {
  assert.equal(formatTokens(0), "0");
  assert.equal(formatTokens(950), "950");
  assert.equal(formatTokens(12_400), "12.4K");
  assert.equal(formatTokens(2_154_270), "2.2M");
  assert.equal(formatTokens(356_617_224), "357M");
  assert.equal(formatTokens(3_000_000_000), "3B");
});

test("a duration shows its two largest units and never goes below zero", () => {
  assert.equal(formatDuration(-5_000), "0s");
  assert.equal(formatDuration(45_000), "45s");
  assert.equal(formatDuration(12 * 60_000), "12m");
  assert.equal(formatDuration((2 * 60 + 14) * 60_000), "2h 14m");
  assert.equal(formatDuration(3 * 3_600_000), "3h");
  assert.equal(formatDuration((3 * 24 + 4) * 3_600_000), "3d 4h");
});

test("an estimated share carries a tilde", () => {
  assert.equal(formatPercent(28, true), "28%");
  assert.equal(formatPercent(27.6, false), "~28%");
});

test("a date reads as its weekday wherever the reader is", () => {
  assert.equal(weekday("2026-12-04"), "Fri");
  assert.equal(weekday("2026-12-07"), "Mon");
  assert.equal(weekday("nonsense"), "");
});

test("figures older than a quarter of an hour are stale", () => {
  const now = Date.parse("2026-12-04T14:00:00Z");
  assert.equal(isStale("2026-12-04T13:53:32Z", now), false);
  assert.equal(isStale("2026-12-04T13:30:00Z", now), true);
  assert.equal(isStale("not a date", now), true);
});

test("parts read as shares of their sum", () => {
  assert.deepEqual(shares([300, 100]), [75, 25]);
  assert.deepEqual(shares([0, 0]), [0, 0]);
  assert.deepEqual(shares([]), []);
});
