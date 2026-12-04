import { useRpc } from "@getpaseo/plugin/client";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useState } from "react";
import { usageRpc } from "../shared/usage";

/** The app rewrites its file about once a minute; asking more often shows nothing new. */
const REFRESH_MS = 60_000;

/** The host's latest LobsterOne figures, asked for again every minute while something shows them. */
export function useUsage(hostId: string) {
  const read = useRpc(usageRpc);
  return useQuery({
    queryKey: ["lobsterone", "usage", hostId],
    queryFn: () => read({}),
    refetchInterval: REFRESH_MS,
  });
}

/** The time, moving on every `everyMs`, for countdowns. */
export function useNow(everyMs: number = 30_000): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), everyMs);
    return () => clearInterval(timer);
  }, [everyMs]);
  return now;
}
