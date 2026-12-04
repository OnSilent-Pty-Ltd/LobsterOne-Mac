import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { z } from "zod";
import type { UsageResult } from "../shared/usage";

/**
 * The file the LobsterOne Mac app rewrites after each poll, first made for its screensaver:
 * a reader with no credentials and no network. The format is the app's
 * `ScreensaverSnapshot`; a file with another `version` is one this plugin does not know.
 * The leaderboard in it is left out: it carries other people's names.
 */
export function snapshotPath(home: string = homedir()): string {
  return join(home, "Library", "Application Support", "LobsterOne", "screensaver.json");
}

const snapshotSchema = z.object({
  version: z.literal(1),
  updated_at: z.string(),
  tokens: z.number(),
  percent_used: z.number(),
  is_real_quota: z.boolean(),
  plan: z.string(),
  is_offline: z.boolean(),
  tokens_per_minute: z.number(),
  resets_at: z.string().optional(),
  seven_day: z.array(z.object({ date: z.string(), tokens: z.number() })),
  sources: z.array(z.object({ name: z.string(), tokens: z.number() })).optional(),
});

export function parseSnapshot(text: string): UsageResult {
  let json: unknown;
  try {
    json = JSON.parse(text);
  } catch {
    return { state: "unreadable" };
  }
  const parsed = snapshotSchema.safeParse(json);
  if (!parsed.success) return { state: "unreadable" };
  const snapshot = parsed.data;
  return {
    state: "ready",
    usage: {
      updatedAt: snapshot.updated_at,
      tokens: snapshot.tokens,
      percentUsed: Math.min(100, Math.max(0, snapshot.percent_used)),
      isRealQuota: snapshot.is_real_quota,
      plan: snapshot.plan,
      isOffline: snapshot.is_offline,
      tokensPerMinute: snapshot.tokens_per_minute,
      resetsAt: snapshot.resets_at ?? null,
      sevenDay: snapshot.seven_day,
      sources: snapshot.sources ?? [],
    },
  };
}

export async function readUsage(path: string = snapshotPath()): Promise<UsageResult> {
  let text: string;
  try {
    text = await readFile(path, "utf8");
  } catch (error) {
    // No file is the ordinary case on a host without the app. Anything else is worth a log line.
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return { state: "absent" };
    console.error("LobsterOne: could not read " + path + ": " + (error as Error).message);
    return { state: "unreadable" };
  }
  return parseSnapshot(text);
}
