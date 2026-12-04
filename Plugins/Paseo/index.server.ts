import type { PluginServerContext } from "@getpaseo/plugin/server";
import { readUsage } from "./server/snapshot";
import { usageRpc } from "./shared/usage";

export default function contribute(server: PluginServerContext) {
  server.handle(usageRpc, () => readUsage());
  return () => {};
}
