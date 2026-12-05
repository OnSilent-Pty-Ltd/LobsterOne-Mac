import { defineRpc } from "@getpaseo/plugin";
import { z } from "zod";

/** What the LobsterOne Mac app last wrote, as the panel shows it. Dates are ISO 8601. */
export const usageSchema = z.object({
  updatedAt: z.string(),
  /** Tokens today, the same figure as the app's menu bar. */
  tokens: z.number(),
  /** Share of the current 5-hour window, 0 to 100. */
  percentUsed: z.number(),
  /** False when the share is the backend's estimate; shown with a "~". */
  isRealQuota: z.boolean(),
  plan: z.string(),
  isOffline: z.boolean(),
  tokensPerMinute: z.number(),
  resetsAt: z.string().nullable(),
  /** Oldest to newest. */
  sevenDay: z.array(z.object({ date: z.string(), tokens: z.number() })),
  /** Today's tokens per connected tool. */
  sources: z.array(z.object({ name: z.string(), tokens: z.number() })),
});

export type Usage = z.infer<typeof usageSchema>;

export const usageResultSchema = z.discriminatedUnion("state", [
  z.object({ state: z.literal("ready"), usage: usageSchema }),
  /** The app has written nothing on this host: not installed, not signed in, or not a Mac. */
  z.object({ state: z.literal("absent") }),
  /** A file is there and this plugin cannot read it: damaged, or from a newer app. */
  z.object({ state: z.literal("unreadable") }),
]);

export type UsageResult = z.infer<typeof usageResultSchema>;

export const usageRpc = defineRpc({
  name: "usage.read",
  input: z.object({}),
  output: usageResultSchema,
});
