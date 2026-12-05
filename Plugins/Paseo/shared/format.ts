/** 950, 12.4K, 2.2M, 1.3B. */
export function formatTokens(tokens: number): string {
  const steps: [number, string][] = [
    [1e9, "B"],
    [1e6, "M"],
    [1e3, "K"],
  ];
  for (const [size, unit] of steps) {
    if (tokens >= size) {
      const value = tokens / size;
      return (value >= 100 ? Math.round(value).toString() : value.toFixed(1).replace(/\.0$/, "")) + unit;
    }
  }
  return Math.round(tokens).toString();
}

/** 45s, 12m, 2h 14m, 3d 4h: the two largest units, never negative. */
export function formatDuration(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  if (seconds < 60) return seconds + "s";
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return minutes + "m";
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return minutes % 60 === 0 ? hours + "h" : hours + "h " + (minutes % 60) + "m";
  const days = Math.floor(hours / 24);
  return hours % 24 === 0 ? days + "d" : days + "d " + (hours % 24) + "h";
}

/** The share as the app shows it: "28%", or "~28%" for an estimate. */
export function formatPercent(percent: number, isReal: boolean): string {
  return (isReal ? "" : "~") + Math.round(percent) + "%";
}

/** Each part as a whole percent of the sum. All zeros when there is nothing to share out. */
export function shares(parts: number[]): number[] {
  const total = parts.reduce((sum, part) => sum + Math.max(0, part), 0);
  return parts.map((part) => (total > 0 ? Math.round((Math.max(0, part) / total) * 100) : 0));
}

/** "Mon" for "2026-12-07". Read as a plain calendar date, so no time zone moves it. */
export function weekday(date: string): string {
  const [year, month, day] = date.split("-").map(Number);
  if (!year || !month || !day) return "";
  return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][new Date(Date.UTC(year, month - 1, day)).getUTCDay()] ?? "";
}

/** The app polls every minute or so; past this the figures are called old. */
export const STALE_AFTER_MS = 15 * 60 * 1000;

export function isStale(updatedAt: string, now: number): boolean {
  const written = Date.parse(updatedAt);
  return Number.isNaN(written) || now - written > STALE_AFTER_MS;
}
